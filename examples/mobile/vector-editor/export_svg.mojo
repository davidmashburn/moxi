"""Incremental, revision-bound SVG and OpenRaster export to a private picker staging file."""
from moxi import host_documents as docs
from std.memory import OwnedPointer
from std.time import perf_counter_ns
from moxi import host_file_export as files
from moxi_vector.ora_writer import OpenRasterWriter
from moxi_vector.studio import Studio, PlainSvgProjection
from moxi_vector.drawing_svg import DrawingSvgPhase
from moxi_vector.sized_svg import SizedDrawingSvg, SizePhase
from moxi_vector.svg_stream import SvgStream, HostedSvgSink

comptime MAX_SVG_BYTES = 256 * 1024 * 1024
comptime VERTEX_BUDGET = 512
comptime SLOT_BUDGET = 128
comptime ADVANCE_BUDGET_NS = 2_000_000
comptime ADVANCE_MAX_SLICES = 32


@fieldwise_init
struct ExportIssue(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime NONE = Self(0)
    comptime EDITABLE = Self(1)
    comptime OPENRASTER = Self(3)
    comptime TOO_LARGE = Self(2)


struct Export(Movable):
    var issue: ExportIssue
    var stream: Optional[SvgStream[HostedSvgSink]]
    var projection: Optional[OwnedPointer[PlainSvgProjection]]
    var editable: Optional[OwnedPointer[SizedDrawingSvg]]
    var ora: Optional[OwnedPointer[OpenRasterWriter]]
    var detail: String
    var revision: UInt64
    var slot: Int

    def __init__(out self):
        self.issue = ExportIssue.NONE
        self.stream = None
        self.projection = None
        self.editable = None
        self.ora = None
        self.detail = ""
        self.revision = 0
        self.slot = 0

    def active(self) -> Bool:
        return Bool(self.stream) or Bool(self.ora)

    def begin_ora(mut self, studio: Studio, width: Float32, height: Float32) raises:
        # Reject lossy conversions before requesting private storage.
        var writer = OwnedPointer(OpenRasterWriter(studio, Float64(width), Float64(height)))
        if self.active() or not docs.begin_openraster():
            raise Error("ORA export unavailable")
        self.issue = ExportIssue.NONE
        self.revision = studio.revision
        self.ora = writer^

    def begin(mut self, studio: Studio, width: Float32, height: Float32,
              editable: Bool = False) -> Bool:
        if self.active() or not docs.begin_svg(editable):
            return False
        self.issue = ExportIssue.NONE
        try:
            self.slot = 0
            self.revision = studio.revision
            self.stream = Optional(SvgStream[HostedSvgSink](HostedSvgSink(), MAX_SVG_BYTES))
            if editable:
                self.editable = OwnedPointer(SizedDrawingSvg(studio, Float64(width), Float64(height), MAX_SVG_BYTES))
            else:
                self.projection = OwnedPointer(PlainSvgProjection(Float64(width),Float64(height)))
                self.stream.value().begin_page(Float64(width), Float64(height))
            return True
        except:
            self.finish(files.FILE_EXPORT_FAILED)
            return False

    def progress(self, studio: Studio) -> String:
        if self.ora:
            return self.ora.value()[].progress()
        var total = max(1, len(studio.marks))
        if self.editable:
            ref plan = self.editable.value()[]
            ref encoder = plan.encoder
            if studio.has_pixels():
                if encoder.phase == DrawingSvgPhase.PROJECTION:
                    var layer = min(encoder.projection.vectors.layer+1,len(studio.layers))
                    return String("Sizing layer " if plan.measuring() else "Saving layer ",
                                  layer, " of ", len(studio.layers))
                if not encoder.images.measured or encoder.images.pending():
                    var label = String("Checking tiles " if not encoder.images.measured else
                                       "Sizing tiles " if plan.measuring() else "Saving tiles ")
                    return String(label,encoder.images.tile," of ",len(encoder.images.keys))
            var position = encoder.scan
            if encoder.phase == DrawingSvgPhase.PROJECTION:
                position = encoder.projection.vectors.position
                for i in range(encoder.projection.vectors.layer):
                    position += len(studio.layers[studio.order.at(i)].slots)
            var percent = min(100, position*100//total)
            if plan.phase == SizePhase.SCAN:
                return String("Checking ", percent, "%")
            if plan.phase == SizePhase.COUNT:
                return String("Sizing art " if encoder.phase == DrawingSvgPhase.PROJECTION else "Sizing data ", percent, "%")
            if encoder.phase == DrawingSvgPhase.PREFLIGHT:
                return String("Preparing ", percent, "%")
            return String("Saving art " if encoder.phase == DrawingSvgPhase.PROJECTION else "Saving data ", percent, "%")
        if self.projection and studio.has_pixels():
            var layer = self.projection.value()[].vectors.layer
            return String("Exporting layer ", min(layer+1,len(studio.layers)), " of ", len(studio.layers))
        return String("Exporting ", self.slot*100//total, "%")

    def finish(mut self, result: Int32):
        self.stream = None
        self.projection = None
        self.editable = None
        self.ora = None
        docs.finish_document(result)

    def cancel(mut self):
        if self.active():
            self.finish(files.FILE_EXPORT_CANCELLED)

    def advance(mut self, studio: Studio) -> Bool:
        """Bound compute per tick while honoring backpressure before each slice."""
        if not self.active():
            return False
        var started = perf_counter_ns()
        for _ in range(ADVANCE_MAX_SLICES):
            if not self._advance_slice(studio):
                return False
            if perf_counter_ns()-started >= ADVANCE_BUDGET_NS:
                return True
        return True

    def _advance_slice(mut self, studio: Studio) -> Bool:
        """Return true for another display tick. Backpressure wakes us separately."""
        if not self.active():
            return False
        if self.revision != studio.revision:
            self.cancel()
            return False
        if not docs.document_ready():
            return False
        var measuring = Bool(self.editable) and self.editable.value()[].measuring()
        try:
            if self.ora:
                if self._write_ora(studio):
                    self.finish(files.FILE_EXPORT_SAVED)
                    return False
                return True
            if self.editable:
                if not self.editable.value()[].advance(self.stream.value(), studio, VERTEX_BUDGET, SLOT_BUDGET):
                    return True
                self.finish(files.FILE_EXPORT_SAVED)
                return False
            ref projection = self.projection.value()[]
            var done = projection.advance(self.stream.value(), studio, VERTEX_BUDGET, SLOT_BUDGET)
            self.slot = projection.vectors.position
            for i in range(projection.vectors.layer):
                self.slot += len(studio.layers[studio.order.at(i)].slots)
            if not done:
                return True
            self.finish(files.FILE_EXPORT_SAVED)
        except error:
            if self.ora:
                self.issue = ExportIssue.OPENRASTER
                self.detail = String(error)
            elif self.editable and (measuring or self.stream.value().exceeded_limit):
                self.issue = ExportIssue.EDITABLE
            elif self.stream.value().exceeded_limit:
                self.issue = ExportIssue.TOO_LARGE
            self.finish(files.FILE_EXPORT_FAILED)
        return False

    def _write_ora(mut self, studio: Studio) raises -> Bool:
        ref writer = self.ora.value()[]
        var done = writer.advance(studio)
        var offset = 0
        while offset < len(writer.output):
            var count = docs.write_document(writer.output[offset:])
            if count <= 0 or count > len(writer.output)-offset:
                raise Error("ORA write failed · Check storage")
            offset += count
        return done
