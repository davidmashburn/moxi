"""Portable native ink workspace. App state belongs to one document window."""
from moxi import app_host as h
from moxi import tool_icons as icons
from std.math import cos, sin
from moxi_vector.svg_import import SvgImportTransform, import_svg_path
from moxi_vector.studio import MAX_PATH_KNOTS
from moxi_vector.fill import fill_valid
from moxi_vector.tilt import TiltState
from moxi_vector.same_paint import SamePaintScan
import recovery as log
import space_label as room
import replica
import transform
import transform_panel as tp
from radial import RadialDraft
from trace_copy import TraceCopy
import base
import shortcuts
from moxi import host_documents as docs
from moxi import host_file_export as files
from moxi_vector.ink import BrushTip, InkSample, InkVertex, InkQuad, ink_quad, LiveInk
from moxi_vector.visibility import InkBounds, VisibilityCursor
from moxi_vector.studio import Studio, LayerStyle, MAX_LAYERS, APPEND_MARK, Mark
from export_svg import Export, ExportIssue, MAX_SVG_BYTES
from moxi_vector.drawing_svg import has_drawing_metadata
from raster import Raster
from eraser import Eraser
from guides import Guides
from nodes import Nodes, GRIP_OFFSET
from shape_tool import ShapeTool, SHAPE_FIRST, SHAPE_FILL
from pen import Pen, PEN_BACK, PEN_CANCEL, PEN_CLOSE, PEN_FINISH, PEN_FILL, connect, draw_path, anchors
from moxi_vector.bezier import BezierPath
from selection import Selection
from camera import Camera, Contact, HistoryTap, UNDO_FINGERS, REDO_FINGERS
from std.time import perf_counter_ns

# A partial image ends on a whole mark or group. One oversized mark or
# transparency group is allowed to exceed this work target.
comptime PAINT_POINTS = 3072
comptime MAX_IDLE_POINTS = 32768
comptime INTERACTIVE_NS = 1_500_000
comptime IDLE_NS = 10_000_000
comptime CLOCK_STRIDE = 32
# Leave the entire late-correction window and its neighboring joins live.
# Splitting opaque display paths can change edge AA. Never split exports.
comptime LIVE_PREFIX_MARGIN = LiveInk.CORRECTION_WINDOW + 8
comptime LIVE_PREFIX_CHUNK = 256
comptime BATCH_THRESHOLD = LIVE_PREFIX_MARGIN + LIVE_PREFIX_CHUNK
comptime PRIMARY_IMAGE = 0
comptime AUXILIARY_IMAGE = 1
comptime OVERLAY_IMAGE = 2
comptime UPPER_CACHE_THRESHOLD = 1000
comptime UPPER_PROBE_LIMIT = 32768
comptime UNDO = 101
comptime REDO = 102
comptime EXPORT = 103
comptime SIZE = 104
comptime ERASE = 105
comptime ZOOM = 106
comptime EDIT = 107
comptime LAYERS = 108
comptime NEW_LAYER = 109
comptime LAYER_DOWN = 110
comptime LAYER_UP = 111
comptime VISIBILITY = 112
comptime LOCK = 113
comptime OPACITY = 114
comptime BRUSHES = 115
comptime SMOOTH = 116
comptime POINTS = 117
comptime LASSO = 118
comptime FOCUS = 119
comptime PRESET = 120
comptime FILL_PRESET = 4
comptime PEN_PRESET = 5
comptime SHAPE_PRESET = 6
comptime TILT_PRESET = 7
comptime FILES = 130
comptime PNG = 131
comptime PNG_SCALE = 132
comptime EDITABLE = 133
comptime LIBRARY = 134
comptime IMPORT = 135
comptime COPY = 140
comptime INSERT_NODE = 142
comptime COLOR_WELL = 143
comptime SELECTION_WELL = 150
comptime APPLY_COLOR = 151
comptime BOX_SELECT = 152
comptime DELETE_SELECTION = 153
comptime DUPLICATE = 154
comptime MIRROR_X = 155
comptime MIRROR_Y = 156
comptime SNAP = 157
comptime PEN_COPY = 158
comptime SAME_RGB = 169
comptime SWATCH = 200
comptime SWATCH_COUNT = 5
comptime CHROME = UInt32(0x1C1F29FF)
comptime PANEL = UInt32(0x343947FF)
comptime PAPER = UInt32(0xFFFFFFFF)
comptime ACCENT = UInt32(0xB8F3CBFF)


def pigment(i: Int) -> UInt32:
    if i == 1:
        return 0x3463D8FF
    if i == 2:
        return 0x138665FF
    if i == 3:
        return 0xD24E39FF
    if i == 4:
        return 0xE69D23FF
    return 0x202332FF


def color_name(i: Int) -> String:
    if i == 1:
        return "Blue"
    if i == 2:
        return "Jade"
    if i == 3:
        return "Red"
    if i == 4:
        return "Gold"
    return "Ink"


@fieldwise_init
struct BrushPreset(ImplicitlyCopyable):
    var name: String
    var diameter: Float64
    var color: UInt32
    var smooth: Float64
    var tip: BrushTip


struct Page(ImplicitlyCopyable):
    var width: Float32
    var height: Float32
    var scale: Float32
    var x: Float32
    var y: Float32

    def __init__(out self):
        self.width = 0
        self.height = 0
        self.x = 0
        self.y = 0
        self.scale = 1

    def fit(mut self, mut camera: Camera, w: Float32, top: Float32, bottom: Float32):
        var available = max(Float32(1), bottom - top)
        if self.width == 0 and w > 1 and available > 1:
            self.width = w
            self.height = available
        self.scale = max(Float32(0.001), min(w / max(Float32(1), self.width), available / max(Float32(1), self.height)))
        self.scale *= camera.zoom
        camera.resize(w, top, bottom, self.width*self.scale, self.height*self.scale)
        self.x = camera.dx + (w - self.width * self.scale) / 2
        self.y = camera.dy + top + (available - self.height * self.scale) / 2

    def contains(self, x: Float32, y: Float32) -> Bool:
        return self.x <= x < self.x + self.width*self.scale and self.y <= y < self.y + self.height*self.scale

    def sample(self, id: Int, x: Float32, y: Float32, pressure: Float32 = 1, time: Float64 = 0) -> InkSample:
        return InkSample(id, Float64((x-self.x)/self.scale), Float64((y-self.y)/self.scale), Float64(pressure), time)

    def px(self, v: InkVertex) -> Float32:
        return self.x + self.scale * Float32(v.x)

    def py(self, v: InkVertex) -> Float32:
        return self.y + self.scale * Float32(v.y)

    def disc(self, v: InkVertex, color: UInt32):
        var d = Float32(v.width)*self.scale
        h.ellipse(self.px(v)-d/2, self.py(v)-d/2, d, d, color)

    def strip(self, q: InkQuad):
        h.path_move(self.px(q.a), self.py(q.a))
        h.path_line(self.px(q.b), self.py(q.b))
        h.path_line(self.px(q.c), self.py(q.c))
        h.path_line(self.px(q.d), self.py(q.d))
        h.path_close()

    def draw(self, points: List[InkVertex], color: UInt32):
        if len(points) > 1:
            h.path_begin()
            for i in range(1, len(points)):
                self.strip(ink_quad(points[i-1], points[i]))
            h.path_paint(color, 1, 0, 0, 0)
        for point in points:
            self.disc(point, color)

    def draw_display(self, points: List[InkVertex], color: UInt32):
        # DISPLAY ONLY. PNG/export retain draw(). Match live-prefix promotion:
        # quads[q] joins points[q] to points[q+1]; strip batch then same discs.
        var n = len(points)
        if n <= BATCH_THRESHOLD or (color & 255) != 255:
            self.draw(points, color)
            return
        self.display_tail(points, color, 0)

    def display_tail(self, points: List[InkVertex], color: UInt32, start: Int):
        var n = len(points)
        for first in range(start, n-1, LIVE_PREFIX_CHUNK):
            var stop = min(first+LIVE_PREFIX_CHUNK, n-1)
            h.path_begin()
            for q in range(first, stop):
                self.strip(ink_quad(points[q], points[q+1]))
            h.path_paint(color, 1, 0, 0, 0)
            for p in range(first, stop):
                self.disc(points[p], color)
        self.disc(points[n-1], color)

    def solid(self, points: List[InkVertex], color: UInt32):
        h.path_begin()
        h.path_move(self.px(points[0]), self.py(points[0]))
        for i in range(1, len(points)):
            h.path_line(self.px(points[i]), self.py(points[i]))
        h.path_close()
        h.path_paint(color, 1, 0, 0, 0)

    def preview_prefix(self, live: LiveInk, color: UInt32, first: Int, stop: Int):
        h.path_begin()
        for i in range(first, stop):
            self.strip(live.quads[i])
        h.path_paint(color, 1, 0, 0, 0)
        for i in range(first, stop):
            self.disc(live.points[i], color)

    def preview(self, live: LiveInk, color: UInt32, filled: Bool, start: Int = 0):
        if filled and len(live.points) >= 3:
            self.solid(live.points, color)
            return
        # Keep the same batch boundaries on cache refusal or while earlier
        # marks are refining. Only the mutable tail includes predictions.
        var offset = start
        if not filled and len(live.points) > BATCH_THRESHOLD and (color & 255) == 255:
            while offset < len(live.quads):
                var stop = min(offset+LIVE_PREFIX_CHUNK, len(live.quads))
                self.preview_prefix(live, color, offset, stop)
                offset = stop
            self.disc(live.points[offset], color)
            offset += 1
        h.path_begin()
        for i in range(offset, len(live.quads)):
            self.strip(live.quads[i])
        for q in live.predicted_quads:
            self.strip(q)
        h.path_paint(color, 1, 0, 0, 0)
        for i in range(offset, len(live.points)):
            self.disc(live.points[i], color)
        for point in live.predicted_points:
            self.disc(point, color)


@fieldwise_init
struct SvgStage(Movable, docs.SvgReceiver):
    var studio: Studio
    var width: Float64
    var height: Float64
    var knots: Int


    def page(mut self, width: Float64, height: Float64) -> Bool:
        if self.width != 0 or not (width >= 1 and width <= base.MAX_PAGE and height >= 1 and height <= base.MAX_PAGE):
            return False
        self.width = Float64(Float32(width))
        self.height = Float64(Float32(height))
        return True

    def path(mut self, text: String, color: UInt32, filled: Bool, width: Float64,
             a: Float64, b: Float64, c: Float64, d: Float64, e: Float64, f: Float64) -> Bool:
        if not self.width:
            return False
        try:
            var curve = import_svg_path(text, SvgImportTransform(a,b,c,d,e,f), filled, MAX_PATH_KNOTS)
            self.knots += curve.count()
            if self.knots > 524288:
                return False
            self.studio.append_curve(curve^, color, width, 0, record=False, filled=filled)
            return True
        except:
            return False


@fieldwise_init
struct InkPrefix(ImplicitlyCopyable):
    # A closed image containing all previous marks and the stable part of
    # exactly one freehand stroke. A nonnegative slot means the stroke ended.
    var epoch: UInt64
    var revision: UInt64
    var image: Int
    var layer: Int
    var slot: Int
    var points: Int
    var expected: Int


# Below this size favor the ordinary cache and avoid redrawing the same
# strokes on every warm frame. Keep the boundary stable at the crossover.
comptime RECENT_MIN_BASE = 1024
comptime RECENT_MARKS = 8
comptime RECENT_PER_MARK = 16
comptime RECENT_POINTS = 64


@fieldwise_init
struct RecentInk(ImplicitlyCopyable):
    # Keep a few short brush marks outside the backing image. Within one
    # epoch the cached boundary only moves forward, even across undo/redo.
    var epoch: UInt64
    var layer: Int
    var cursor: Int
    var marks: Int

    def accepts(self, item: Mark) -> Bool:
        return (item.layer == self.layer and not item.hidden and not item.filled
                and item.curve < 0 and item.placement < 0 and 0 < len(item.points) <= RECENT_PER_MARK)

    def prepare(mut self, studio: Studio, epoch: UInt64, flush: Bool) -> Int:
        var same = self.layer == studio.current_layer and self.epoch == epoch
        var floor = self.cursor if same else 0
        self.layer = studio.current_layer
        self.epoch = epoch
        self.cursor = studio.cursor
        self.marks = len(studio.marks)
        var points = 0
        if not flush:
            while self.cursor > floor and self.marks > RECENT_MIN_BASE and studio.cursor-self.cursor < RECENT_MARKS:
                if studio.history[self.cursor-1] != APPEND_MARK:
                    break
                ref mark = studio.marks[self.marks-1]
                if not self.accepts(mark) or points+len(mark.points) > RECENT_POINTS:
                    break
                points += len(mark.points)
                self.cursor -= 1
                self.marks -= 1
        return studio.cursor-self.cursor

    def retains(self, studio: Studio, epoch: UInt64, redo: Bool) -> Bool:
        if self.epoch != epoch or self.layer != studio.current_layer:
            return False
        # More than one input can arrive between paints. Validate the whole
        # uncached suffix, falling back on very long unpainted bursts.
        var n = studio.cursor-self.cursor
        if not 0 <= n <= 2*RECENT_MARKS or len(studio.marks)-self.marks != n:
            return False
        for i in range(n):
            if studio.history[self.cursor+i] != APPEND_MARK or not self.accepts(studio.marks[self.marks+i]):
                return False
        if not redo:
            return n > 0
        return (studio.can_redo() and studio.history[studio.cursor] == APPEND_MARK
                and len(studio.undone) > 0 and self.accepts(studio.undone[len(studio.undone)-1]))


struct App(h.HostedApp):
    @staticmethod
    def import_kind(prefix: Span[UInt8, _], size: Int) -> Int:
        if size > MAX_SVG_BYTES:
            return docs.IMPORT_TOO_LARGE
        if has_drawing_metadata(prefix):
            return docs.IMPORT_EDITABLE
        return docs.IMPORT_PATHS

    @staticmethod
    def import_paths(context: docs.DocumentTransfer) -> Int32:
        var stage = SvgStage(Studio(), 0, 0, 0)
        if not context.parse_svg(stage) or not stage.knots:
            return 0
        try:
            var copy = base.CopyCursor()
            while not copy.advance(stage.studio, stage.width, stage.height, context):
                pass
            return 1
        except:
            return 0


    @staticmethod
    def import_drawing(context: docs.DocumentTransfer) -> Int32:
        try:
            base.stage(context)
            return 1
        except:
            return 0

    def drawing_copy(mut self, context: docs.DocumentTransfer, first: Bool) -> Int32:
        if first:
            self.copy_cursor = base.CopyCursor()
        try:
            var done = self.copy_cursor.advance(
                self.studio, Float64(self.page.width), Float64(self.page.height), context)
            return docs.COPY_DONE if done else docs.COPY_MORE
        except:
            return docs.COPY_FAILED

    var copy_cursor: base.CopyCursor
    var studio: Studio
    var page: Page
    var selection: Selection
    var tracing: Optional[TraceCopy]
    var matching: Optional[SamePaintScan]
    var transform_draft: Optional[tp.TransformPanel]
    var repeating: Optional[RadialDraft]
    var focused: Bool
    var showing_layers: Bool
    var showing_brushes: Bool
    var tilt: TiltState
    var presets: List[BrushPreset]
    var preset: Int
    var stylus: Bool
    var pointer: Int
    var status: String
    var recent: RecentInk
    var prefix: InkPrefix
    var live_prefix_from: Int
    var layer_epoch: UInt64
    var viewport: InkBounds
    var pending_epoch: UInt64
    var cache_upper: Bool
    var overlay_start: Int
    var paint_deadline: Int
    var interactive_paint: Bool
    var pending_from: Int
    var pending_total: Int
    var journal: log.Recovery
    var eraser: Eraser
    var guides: Guides
    var release_requested: Bool
    var selection_color: UInt32
    var nodes: Nodes
    var pen: Pen
    var shape: ShapeTool
    var export_job: Export
    var raster: Raster
    var file_menu: Bool
    var camera: Camera
    var history_tap: HistoryTap
    var paper_top: Float32
    var paper_bottom: Float32
    var compact_brushes: Bool

    def __init__(out self) raises:
        self.selection = Selection()
        self.tracing = None
        self.matching = None
        self.transform_draft = None
        self.repeating = None
        self.focused = False
        self.showing_layers = False
        self.showing_brushes = False
        self.preset = 0
        self.tilt = TiltState()
        self.presets = List[BrushPreset]()
        self.presets.append(BrushPreset("Ink", 6, pigment(0), 0, BrushTip.ROUND))
        self.presets.append(BrushPreset("Sketch", 2, pigment(1), 0.4, BrushTip.ROUND))
        self.presets.append(BrushPreset("Taper", 12, pigment(0), 0.75, BrushTip.TAPER))
        self.presets.append(BrushPreset("Angle", 22, pigment(0), 0.5, BrushTip.ANGLED))
        self.presets.append(BrushPreset("Fill", 22, pigment(4), 0.4, BrushTip.ROUND))
        self.presets.append(BrushPreset("Pen", 3, pigment(0), 0, BrushTip.ROUND))
        self.presets.append(BrushPreset("Shape", 3, pigment(4), 0, BrushTip.ROUND))
        self.presets.append(BrushPreset("Tilt", 22, pigment(0), 0.5, BrushTip.ANGLED))
        self.shape = ShapeTool()
        self.pen = Pen()
        self.copy_cursor = base.CopyCursor()
        self.export_job = Export()
        self.raster = Raster()
        self.file_menu = False
        self.eraser = Eraser()
        self.guides = Guides()
        self.release_requested = False
        self.nodes = Nodes()
        self.camera = Camera()
        self.history_tap = HistoryTap()
        self.paper_top = 0
        self.paper_bottom = 0
        self.compact_brushes = False
        self.recent = RecentInk(0, -1, 0, 0)
        self.prefix = InkPrefix(0, 0, 0, 0, -1, 0, 0)
        self.live_prefix_from = 0
        self.layer_epoch = 1
        self.pending_epoch = 0
        self.cache_upper = False
        self.overlay_start = 0
        self.viewport = InkBounds.uncullable()
        self.paint_deadline = 0
        self.interactive_paint = False
        self.pending_from = 0
        self.pending_total = 0
        self.journal = log.Recovery()
        self.studio = Studio()
        self.selection_color = 0
        self.page = Page()
        self.stylus = False
        self.pointer = 0
        self.status = "Moxi Ink"

    def frame(mut self, width: Float32, height: Float32, top_inset: Float32,
              bottom_inset: Float32, dt: Float32) -> Bool:
        h.begin(CHROME)
        h.set_canvas_captures_pan(True)
        h.enable_ink(True)
        var top = top_inset - 50 if self.focused else top_inset + 6
        var bottom = height - bottom_inset - Float32(0 if self.focused else 60)
        var loading = self.journal.status == log.WAITING
        var keep_loading = self.journal.refresh(self.studio)
        if not self.journal.writable() and self.busy():
            # A queued write may fail while a second gesture is in progress.
            # Roll back the preview, leaving the last completed edit exportable.
            self.cancel()
        if loading:
            # Undo followed by append can replace a prefix at equal count.
            self.layer_epoch += 1
            if self.journal.has_header:
                self.page.width = self.journal.page_width
                self.page.height = self.journal.page_height
        if self.repeating:
            self.advance_radial()
            keep_loading = keep_loading or Bool(self.repeating)
        if self.tracing:
            self.advance_trace()
            keep_loading = keep_loading or Bool(self.tracing)
        if self.matching:
            self.advance_match()
            keep_loading = keep_loading or Bool(self.matching)
        var selecting = self.selection.advance(self.studio)
        if self.eraser.advance(self.studio):
            self.finish_erase()
            self.layer_epoch += 1
        elif self.eraser.failed:
            self.status = "Erase cancelled · Try a shorter stroke"
            self.eraser.failed = False
        elif self.eraser.pending:
            selecting = selecting or self.eraser.pending.value().queued > 0
        if self.release_requested:
            self.trim()
        var old = self.page
        if self.paper_top != top+50 or self.paper_bottom != bottom:
            self.camera.navigating = False
            self.camera.tracking = False
        self.paper_top = top+50
        self.paper_bottom = bottom
        self.compact_brushes = width-16 < 72*Float32(len(self.presets))
        self.page.fit(self.camera, width, self.paper_top, bottom)
        var page = self.page
        if page.x != old.x or page.y != old.y or page.scale != old.scale:
            self.layer_epoch += 1
            self.cancel()
        var min_x = max(Float32(0), page.x)
        var min_y = max(self.paper_top, page.y)
        var w = min(width, page.x+page.width*page.scale)-min_x
        var ht = min(bottom, page.y+page.height*page.scale)-min_y
        if w > 0 and ht > 0:
            h.rect(min_x, min_y, w, ht, 0, PAPER)
            h.clip(min_x, min_y, w, ht, 0)
            # An unfinished replay may still undo or replace any earlier mark.
            # Wait for its final revision before constructing the first image.
            if self.journal.status != log.WAITING:
                var lo = page.sample(0, min_x, min_y)
                var hi = page.sample(0, min_x+w, min_y+ht)
                self.viewport = InkBounds(lo.x, lo.y, hi.x, hi.y)
                self.paint(dt)
            if self.eraser.active:
                var r = Float32(self.eraser.radius)*page.scale
                var x = page.x+Float32(self.eraser.point.x)*page.scale-r
                var y = page.y+Float32(self.eraser.point.y)*page.scale-r
                h.stroke_ellipse(x, y, 2*r, 2*r, 3, PAPER)
                h.stroke_ellipse(x, y, 2*r, 2*r, 1, CHROME)
            if self.pen.draft.count():
                self.pen.preview(page.x,page.y,page.scale,self.studio.color,self.studio.diameter)
            if self.transform_draft:
                self.transform_draft.value().overlay(self.studio, page.x, page.y, page.scale,
                                                     Float64(page.width), Float64(page.height))
            elif self.selection.enabled:
                self.selection.overlay(self.studio, page.x, page.y, page.scale)
            elif self.nodes.slot >= 0:
                self.handles(min_x+w)
            if self.pen.active or self.shape.active or self.nodes.active:
                self.guides.overlay(page.x, page.y, page.scale)
            h.pop_clip()
        if self.raster.active():
            self.paint_strip()
        var exporting = self.export_job.advance(self.studio)
        var result = files.hosted_file_export_status()
        if result == files.FILE_EXPORT_SAVED:
            self.status = "Saved"
        elif result == files.FILE_EXPORT_CANCELLED:
            self.status = "Moxi Ink"
        elif result == files.FILE_EXPORT_FAILED:
            if self.export_job.issue == ExportIssue.EDITABLE:
                self.status = "Editable SVG unavailable · Try Plain SVG"
            elif self.export_job.issue == ExportIssue.TOO_LARGE:
                self.status = "SVG over 256 MiB · Try PNG"
            else:
                self.status = "Export failed · Check storage"
            self.export_job.issue = ExportIssue.NONE
        if result >= files.FILE_EXPORT_SAVED:
            files.acknowledge_hosted_file_export()
        var idle = not self.busy() and not self.camera.navigating and self.journal.status != log.WAITING
        var keys = Int(shortcuts.ALL) if idle else 0
        if not self.studio.cursor or not self.journal.writable():
            keys &= ~(1 << (shortcuts.KEY_UNDO-1))
        if not self.studio.can_redo() or not self.journal.writable():
            keys &= ~(1 << (shortcuts.KEY_REDO-1))
        if not self.studio.visible_count() or self.export_job.active() or self.raster.active() or result == files.FILE_EXPORT_PENDING:
            keys &= ~(1 << (shortcuts.KEY_EXPORT-1))
        if not self.journal.writable():
            keys &= ~(1 << (shortcuts.KEY_FOCUS-1))
        if self.selected_slot() < 0 or not self.journal.writable():
            keys &= ~((1 << (shortcuts.KEY_DELETE-1)) | (1 << (shortcuts.KEY_DUPLICATE-1)))
        var selection_size = len(self.selection.result.slots) if self.selection.enabled else 1
        var fits_copy = (selection_size <= replica.COPY_MARKS
                         and len(self.studio.marks)+selection_size <= log.MAX_MARKS)
        if not fits_copy:
            keys &= ~(1 << (shortcuts.KEY_DUPLICATE-1))
        if not self.dismissible():
            keys &= ~(1 << (shortcuts.KEY_ESCAPE-1))
        var drafting = self.pen.draft.count() > 0
        var pen_idle = idle
        if drafting:
            keys = ((1 << (shortcuts.KEY_UNDO-1)) | (1 << (shortcuts.KEY_FIT-1)) | (1 << (shortcuts.KEY_ESCAPE-1))) if idle else 0
            idle = False
        if self.eraser.finishing or self.tracing or self.matching or self.transform_draft:
            keys = 1 << (shortcuts.KEY_ESCAPE-1)
        shortcuts.publish(keys)
        if self.focused and self.eraser.finishing:
            h.button(ERASE, width-54, top_inset+6, 44, 44, "Cancel erase", icons.CANCEL,
                     h.STYLE_TOOL, PANEL, PAPER, 14)
            h.end()
            return True
        var stroke_full = self.stroke_full()
        var denied = self.journal.admission != log.ADMITTED or stroke_full
        if self.focused and not drafting and not denied and self.journal.writable() and len(self.studio.marks) < log.MAX_MARKS:
            h.button(FOCUS, width-54, top_inset+6, 44, 44, "Show tools", icons.RESTORE,
                     h.STYLE_TOOL, PANEL, PAPER, 14)
            h.control_state(FOCUS, idle, False)
            h.end()
            return keep_loading or selecting or exporting or self.pending_total > 0
        if self.focused:
            self.focused = False
            h.end()
            return True
        var title = self.status
        if self.journal.status == log.WAITING:
            title = String("Opening · ", len(self.studio.marks), " strokes")
        elif self.journal.status == log.READ_ONLY:
            title = "Recovered · Export SVG"
        elif self.journal.status == log.NO_SPACE:
            title = "Disk full · Export SVG"
        elif self.journal.status == log.FAILED:
            title = "Unsaved · Export SVG"
        elif self.transform_draft:
            title = "Radial repeat" if self.transform_draft.value().radial else "Transform copy"
        elif self.matching:
            ref scan = self.matching.value()
            title = String("Matching ", scan.position*100//max(1,scan.total_count), "%")
        elif self.tracing:
            title = "Fitting Pen copy…"
        elif self.eraser.finishing:
            title = "Erasing…"
        elif len(self.studio.marks) >= log.MAX_MARKS:
            title = "Stroke limit · Start a new drawing"
        elif self.pending_total:
            title = String("Drawing ", self.pending_from*100//self.pending_total, "%")
        var index = self.studio.current_layer
        var style = self.studio.layers[index].style
        if title == "Moxi Ink" and not self.studio.editable(index):
            title = String("Layer ", index+1, " locked" if style.visible else " hidden")
        if title == "Moxi Ink" and self.selection.enabled and selection_size:
            title = String(selection_size, " selected")
        if title == "Moxi Ink" and self.preset == PEN_PRESET and not self.nodes.selected and not self.eraser.selected:
            title = "Tap to place · Drag to curve" if not drafting else String(self.pen.draft.count(), " nodes · Tap first to close")
        var right = width - 8
        var step_top = min(Float32(82), (width-16)/8)
        var tool_x = right-step_top*8
        var tool_bg = ACCENT if self.eraser.selected else PANEL
        var tool_fg = CHROME if self.eraser.selected else PAPER
        var warning = False
        if self.journal.writable():
            if stroke_full:
                warning = True
                title = "Stroke full · Lift to finish"
            elif denied:
                warning = True
                if self.journal.admission == log.FILE_LIMIT:
                    title = "Edit too large · Save a copy in Files"
                elif self.journal.admission == log.QUEUE_LIMIT:
                    title = "Edit skipped · Retry after saving"
                else:
                    title = "Edit skipped · Check drawing"
            elif self.journal.remaining() <= log.CAPACITY_WARNING:
                title = "Drawing nearly full · Save a copy in Files"
                warning = True
        # A full or recovered journal can still be exported. Keep progress
        # and the result of the rescue attempt visible above capacity advice.
        if self.export_job.active():
            title = self.export_job.progress(self.studio)
        elif self.raster.active():
            title = String("PNG ", self.raster.row*100//self.raster.height, "%")
        elif result == files.FILE_EXPORT_FAILED:
            title = self.status
        # Allow room for the whole advisory even on iPad in portrait.
        if tool_x >= Float32(max(113, 9*title.byte_length()+20)) and not warning:
            h.text(1, 14, top, tool_x-20, 44, title, 16, weight=h.WEIGHT_BOLD, color=PAPER)
        elif title != "Moxi Ink":
            h.rect(0, top+50, width, 30, 0, CHROME)
            h.text(1, 12, top+50, width-24, 30, title, 14, weight=h.WEIGHT_BOLD, color=PAPER)
        var zoom_title = String("2×") if self.camera.zoom == 1 else String("Fit")
        h.button(ZOOM, tool_x, top, step_top-4, 44, zoom_title, "", h.STYLE_TOOL, PANEL, PAPER, 14)
        h.control_state(ZOOM, idle, False)
        var layer_bg = ACCENT if self.showing_layers else PANEL
        var layer_fg = CHROME if self.showing_layers else PAPER
        var layer_name = String("Layers, layer ", index+1)
        h.button(LAYERS, tool_x+step_top, top, step_top-4, 44, layer_name, icons.LAYERS, h.STYLE_TOOL, layer_bg, layer_fg, 14)
        h.control_state(LAYERS, idle, self.showing_layers)
        var drawing = not self.eraser.selected and not self.nodes.selected
        var brush_bg = ACCENT if drawing else PANEL
        var brush_fg = CHROME if drawing else PAPER
        h.button(BRUSHES, tool_x+2*step_top, top, step_top-4, 44, String("Brushes, ", self.presets[self.preset].name),
                 icons.SHAPES if self.preset == SHAPE_PRESET else icons.PEN if self.preset == PEN_PRESET else (icons.FILL if self.preset == FILL_PRESET else icons.BRUSH), h.STYLE_TOOL, brush_bg, brush_fg, 14)
        h.control_state(BRUSHES, idle, drawing)
        var edit_bg = ACCENT if self.nodes.selected else PANEL
        var edit_fg = CHROME if self.nodes.selected else PAPER
        h.button(EDIT, tool_x+3*step_top, top, step_top-4, 44, "Edit", icons.EDIT_NODES, h.STYLE_TOOL, edit_bg, edit_fg, 14)
        h.control_state(EDIT, idle, self.nodes.selected)
        h.button(ERASE, tool_x+4*step_top, top, step_top-4, 44,
                 "Cancel" if self.eraser.finishing else "Eraser",
                 icons.CANCEL if self.eraser.finishing else icons.ERASE, h.STYLE_TOOL, tool_bg, tool_fg, 14)
        h.control_state(ERASE, idle or self.eraser.finishing, self.eraser.selected)
        h.button(UNDO, right-step_top*3, top, step_top-4, 44, "Undo", icons.UNDO, h.STYLE_TOOL, PANEL, PAPER, 14)
        h.control_state(UNDO, idle and self.journal.writable() and self.studio.cursor > 0, False)
        h.button(REDO, right-step_top*2, top, step_top-4, 44, "Redo", icons.REDO, h.STYLE_TOOL, PANEL, PAPER, 14)
        h.control_state(REDO, idle and self.journal.writable() and self.studio.can_redo(), False)
        var running = self.export_job.active() or self.raster.active()
        h.button(FILES, right-step_top, top, step_top, 44, "Stop" if running else "Files and export",
                 "" if running else icons.DOCUMENTS, h.STYLE_TOOL,
                 PANEL if self.file_menu else ACCENT, PAPER if self.file_menu else CHROME, 14)
        h.control_state(FILES, idle and (running or result != files.FILE_EXPORT_PENDING), self.file_menu)
        var rail = min(width-16, Float32(650))
        var left = (width - rail)/2
        if self.transform_draft:
            self.transform_draft.value().controls(left,bottom,rail,CHROME,PANEL,PAPER,ACCENT,Bool(self.repeating))
            h.end()
            return keep_loading or selecting or exporting or self.pending_total > 0
        if drafting:
            self.pen.controls(left,bottom+8,rail,pen_idle,PANEL,PAPER,ACCENT,CHROME)
            h.end()
            return keep_loading or selecting or exporting or self.pending_total > 0
        if self.file_menu:
            self.file_controls(left, bottom, rail, idle)
            h.end()
            return keep_loading or selecting or exporting or self.pending_total > 0
        if self.showing_layers:
            self.layer_controls(left, bottom, rail, idle)
            h.end()
            return keep_loading or selecting or exporting or self.pending_total > 0
        if self.nodes.selected:
            var first = min(Float32(78), max(Float32(40), (rail-206)/3))
            var lasso = self.selection.enabled
            var box = lasso and self.selection.rectangular
            var loop = lasso and not box
            var compact = first < 68
            h.button(POINTS, left, bottom+8, first, 44, "Nodes", icons.EDIT_NODES if compact else "", h.STYLE_TOOL,
                     PANEL if lasso else ACCENT, PAPER if lasso else CHROME, 14)
            h.control_state(POINTS, idle, not lasso)
            h.button(LASSO, left+first+4, bottom+8, first, 44, "Lasso", icons.FREE_SELECT if compact else "", h.STYLE_TOOL,
                     ACCENT if loop else PANEL, CHROME if loop else PAPER, 14)
            h.control_state(LASSO, idle, loop)
            h.button(BOX_SELECT, left+2*first+8, bottom+8, first, 44, "Box", icons.BOX_SELECT if compact else "", h.STYLE_TOOL,
                     ACCENT if box else PANEL, CHROME if box else PAPER, 14)
            h.control_state(BOX_SELECT, idle, box)
            var hint = String("Tap a stroke") if self.nodes.slot < 0 else String("Drag point or width")
            if self.nodes.slot >= 0 and self.studio.marks[self.nodes.slot].filled:
                hint = "Drag a point"
            var target = self.selected_slot()
            if target >= 0 and not selecting:
                ref source = self.studio.marks[target]
                var traceable = not lasso and not source.filled and source.curve < 0 and len(source.points) >= 2
                var step_copy = (rail+4)/Float32(6 if traceable else 5)
                var narrow = step_copy < 88
                var y_copy = bottom-46
                h.rect(left-8, y_copy-6, rail+16, 56, 12, CHROME)
                var copy_ready = idle and self.journal.writable() and fits_copy
                h.button(DUPLICATE, left, y_copy, step_copy-4, 44, "Duplicate", icons.DUPLICATE if narrow else "", h.STYLE_TOOL, PANEL, PAPER, 14)
                h.button(MIRROR_X, left+step_copy, y_copy, step_copy-4, 44, "Mirror L/R", icons.MIRROR_HORIZONTALLY if narrow else "", h.STYLE_TOOL, PANEL, PAPER, 14)
                h.button(MIRROR_Y, left+2*step_copy, y_copy, step_copy-4, 44, "Mirror T/B", icons.MIRROR_VERTICALLY if narrow else "", h.STYLE_TOOL, PANEL, PAPER, 14)
                h.button(tp.SHOW, left+3*step_copy, y_copy, step_copy-4, 44,
                         "Transform", icons.TRANSFORM if narrow else "", h.STYLE_TOOL, PANEL, PAPER, 14)
                h.control_state(tp.SHOW, copy_ready, False)
                var matching = Bool(self.matching)
                h.button(SAME_RGB, left+4*step_copy, y_copy, step_copy-4, 44,
                         "Cancel" if matching else "Same RGB", (icons.CANCEL if matching else icons.SAMPLE_COLOR) if narrow else "",
                         h.STYLE_TOOL, PANEL, PAPER, 14)
                h.control_state(SAME_RGB, idle or matching, False)
                if traceable:
                    h.button(PEN_COPY, left+5*step_copy, y_copy, step_copy-4, 44,
                             "Cancel" if self.tracing else "Pen copy", (icons.CANCEL if self.tracing else icons.TRACE) if step_copy < 72 else "", h.STYLE_TOOL, PANEL, PAPER, 14)
                    h.control_state(PEN_COPY, copy_ready or Bool(self.tracing), False)
                h.control_state(DUPLICATE, copy_ready, False)
                h.control_state(MIRROR_X, copy_ready, False)
                h.control_state(MIRROR_Y, copy_ready, False)
                # Stage the well separately so scrubbing a spectrum never
                # commits one million-object edit for each slider event.
                var x = left+3*first+12
                var color = self.selection_color
                if not color:
                    color = self.studio.marks[target].color | 255
                h.button(SELECTION_WELL, x, bottom+8, 44, 44, "Selection color", "",
                         h.STYLE_COLOR_WELL, color, PAPER, 0)
                h.control_state(SELECTION_WELL, idle and self.journal.writable(), False)
                var midpoint = not lasso and self.studio.marks[target].curve >= 0
                var button = min(Float32(44), (rail-3*first-72)/3)
                var extra = (button+4)*Float32(2 if midpoint else 1)
                var room = left+rail-x-48-extra
                h.button(DELETE_SELECTION, left+rail-button, bottom+8, button, 44,
                         "Delete selection", icons.DELETE, h.STYLE_TOOL, PANEL, PAPER, 14)
                h.control_state(DELETE_SELECTION, idle and self.journal.writable(), False)
                var apply = String("Apply") if not lasso else String("Apply · ", len(self.selection.result.slots))
                h.button(APPLY_COLOR, x+48, bottom+8, room, 44,
                         apply, icons.CONFIRM if room < Float32(102 if lasso else 60) else "", h.STYLE_TOOL, ACCENT, CHROME, 14)
                h.control_state(APPLY_COLOR, idle and self.journal.writable() and self.selection_color != 0, False)
                if midpoint:
                    h.button(INSERT_NODE, left+rail-2*button-4, bottom+8, button, 44,
                             "Insert midpoint", icons.INSERT, h.STYLE_TOOL, PANEL, PAPER, 14)
                    h.control_state(INSERT_NODE, idle and self.journal.writable(), False)
                h.end()
                return keep_loading or exporting or self.pending_total > 0
            if lasso:
                var n = len(self.selection.result.slots)
                hint = String("Drag a box" if box else "Loop around ink") if not n else String(n, " selected · Drag")
                if selecting:
                    hint = "Selecting…"
                elif self.selection.failed:
                    hint = "Try a smaller loop"
            h.text(2, left+3*first+16, bottom+8, rail-3*first-16, 44, hint, 13, weight=h.WEIGHT_BOLD, color=PAPER)
            h.end()
            return keep_loading or selecting or exporting or self.pending_total > 0
        if self.showing_brushes:
            self.brush_controls(left, bottom, rail, idle)
        elif self.preset == SHAPE_PRESET and not self.eraser.selected:
            self.shape.controls(left, bottom, rail, idle, PANEL, PAPER, ACCENT, CHROME)
        var step = min(Float32(48), max(Float32(36), (rail-100)/(SWATCH_COUNT+1)))
        for i in range(SWATCH_COUNT):
            var x = left + Float32(i)*step
            var chosen = not self.nodes.selected and not self.eraser.selected and self.studio.color == pigment(i)
            if chosen:
                h.ellipse(x+2, bottom+32-step/2, step-4, step-4, PAPER)
                h.ellipse(x+4, bottom+34-step/2, step-8, step-8, CHROME)
            elif i == 0:
                h.ellipse(x+5, bottom+35-step/2, step-10, step-10, 0x767F98FF)
            h.button(Int32(SWATCH+i), x, bottom+30-step/2, step, step, color_name(i), "",
                     h.STYLE_SWATCH, pigment(i), PAPER, (step-12)/2)
            h.control_state(Int32(SWATCH+i), idle, chosen)
        var well = left + step*SWATCH_COUNT
        h.button(COLOR_WELL, well, bottom+8, 44, 44, "Ink color", "",
                 h.STYLE_COLOR_WELL, self.studio.color, PAPER, 0)
        h.control_state(COLOR_WELL, idle, False)
        var start = well + 54
        var d = Float32(self.studio.diameter)
        var tool_size = max(Float32(12), d) if self.eraser.selected else d
        h.ellipse(start+12-tool_size/2, bottom+30-tool_size/2, tool_size, tool_size, PAPER)
        h.slider(SIZE, start+32, bottom+8, max(Float32(20), left+rail-start-32), 44,
                 "Brush diameter", (d-1)/23, ACCENT, PANEL)
        h.control_state(SIZE, idle, False)
        h.end()
        return keep_loading or selecting or exporting or self.pending_total > 0

    def paint_range(self, first: Int, stop: Int, var skip: Int,
                    limited: Bool = False, inside_group: Bool = False,
                    exporting: Bool = False, finish: Int = -1) -> Int:
        # All refinements in this frame share a deadline. Never divide
        # a mark or a committed transparency group across publications.
        var remaining = PAINT_POINTS if self.interactive_paint or inside_group or self.paint_deadline == 0 else MAX_IDLE_POINTS
        var clock_check = 0
        var painted = False
        var base = 0
        for i in range(first, stop):
            ref layer = self.studio.layers[i]
            if finish >= 0 and base >= finish:
                return finish
            var limit = len(layer.slots) if finish < 0 else min(len(layer.slots), finish-base)
            var start = min(skip, limit)
            skip -= start
            if not layer.style.visible or start == limit:
                base += limit
                continue
            if limited and (remaining <= 0 or (painted and self.paint_deadline > 0 and Int(perf_counter_ns()) >= self.paint_deadline)):
                return base + start
            if limited and self.interactive_paint and layer.style.opacity < 100 and not inside_group:
                return base + start
            if layer.style.opacity < 100 and not inside_group:
                h.begin_ink_opacity(layer.style.opacity)
            # Use the actual paper clip in document coordinates. Two view
            # points cover antialiasing, with a guard for Float32 transforms.
            var guard = 2.0/Float64(self.page.scale) + 1e-6*max(
                Float64(self.page.width), Float64(self.page.height))
            var pos = start
            var cursor = VisibilityCursor(layer.visibility, self.viewport, len(layer.slots), start, guard)
            var indexed = not cursor.all_visible
            while pos < limit:
                if indexed:
                    try:
                        pos = cursor.next(layer.visibility)
                        if pos < 0 or pos >= limit:
                            break
                    except:
                        # Fall back from the next unpainted position.
                        indexed = False
                ref mark = self.studio.marks[layer.slots[pos]]
                if not mark.hidden:
                    if limited and (inside_group or layer.style.opacity == 100):
                        if remaining <= 0:
                            return base + pos
                        if clock_check <= 0:
                            if painted and self.paint_deadline > 0 and Int(perf_counter_ns()) >= self.paint_deadline:
                                return base + pos
                            clock_check = CLOCK_STRIDE
                        clock_check -= 1
                    var cost = (self.studio.curve_info[Int(mark.curve)].samples
                                if mark.curve >= 0 else len(mark.points))
                    if limited and self.interactive_paint and cost > PAINT_POINTS:
                        return base + pos
                    var positioned = self.page
                    if mark.placement >= 0:
                        var delta = self.studio.offset(layer.slots[pos])
                        positioned.x += positioned.scale*Float32(delta.x)
                        positioned.y += positioned.scale*Float32(delta.y)
                    if mark.curve >= 0:
                        draw_path(self.studio.curves[Int(mark.curve)], positioned.x, positioned.y,
                                  positioned.scale, mark.color, self.studio.curve_info[Int(mark.curve)].width, mark.filled)
                    elif mark.filled:
                        positioned.solid(mark.points, mark.color)
                    elif exporting:
                        positioned.draw(mark.points, mark.color)
                    else:
                        positioned.draw_display(mark.points, mark.color)
                    remaining -= cost
                    painted = True
                    if cost >= 256:
                        clock_check = 0
                pos += 1
            if layer.style.opacity < 100 and not inside_group:
                h.end_ink_opacity()
            base += limit
        return base

    def paint_strip(mut self):
        var rows = self.raster.acquire(self.studio.revision)
        if rows <= 0:
            return
        var view = self.page
        var bounds = self.viewport
        self.page.x = 0
        self.page.y = 0
        self.page.scale = Float32(self.raster.scale)
        self.viewport = self.raster.viewport(rows, view.width)
        # The strip buffer starts transparent. Exclude the white paper,
        # viewport cache, tool overlays and live input from this pass.
        _ = self.paint_range(0, len(self.studio.layers), 0, exporting=True)
        self.page = view
        self.viewport = bounds
        self.raster.submit(rows)

    def file_controls(self, left: Float32, bottom: Float32, rail: Float32, idle: Bool):
        var panel = room.file_layout(self.paper_top, bottom)
        var row = panel.row
        var y = panel.top+8
        var step = row+panel.gap
        var ready = idle and self.studio.visible_count() > 0
        h.rect(left-8, panel.top, rail+16, panel.height, 12, CHROME)
        h.button(COPY, left, y, rail, row, "Save a copy without history", "", h.STYLE_TOOL, PANEL, PAPER, 15)
        h.control_state(COPY, idle and self.journal.status != log.SAVING, False)
        var can_switch = idle and (self.journal.status == log.READY or self.journal.status == log.READ_ONLY)
        var half = (rail+6)/2
        h.button(LIBRARY, left, y+step, half-6, row, "Drawings", "", h.STYLE_TOOL, PANEL, PAPER, 15)
        h.control_state(LIBRARY, can_switch, False)
        h.button(IMPORT, left+half, y+step, half-6, row, "Open SVG", "", h.STYLE_TOOL, PANEL, PAPER, 15)
        h.control_state(IMPORT, can_switch, False)
        h.button(EDITABLE, left, y+2*step, rail, row, "Save editable SVG · includes hidden layers", "", h.STYLE_TOOL, ACCENT, CHROME, 14)
        h.control_state(EDITABLE, idle, False)
        var live = len(self.studio.marks)-self.studio.hidden_count
        # Count live artwork across all layers, including hidden layers.
        var layers = len(self.studio.layers)
        var counts = String("Loading marks…")
        if self.journal.status != log.WAITING:
            counts = String(live, " mark" if live == 1 else " marks", " · ",
                            layers, " layer" if layers == 1 else " layers")
        h.text(5, left+4, y+3*step, rail-96, row/2, counts, 12, color=PAPER)
        h.text(6, left+4, y+3*step+row/2, rail-96, row/2,
               room.journal_label(self.journal.remaining(), self.journal.status), 12, color=PAPER)
        h.button(PNG_SCALE, left+rail-80, y+3*step, 80, row, String(self.raster.scale, "× PNG"), "", h.STYLE_TOOL, PANEL, PAPER, 14)
        h.control_state(PNG_SCALE, idle, False)
        h.button(EXPORT, left, y+4*step, half-6, row, "Plain SVG", "", h.STYLE_TOOL, PANEL, PAPER, 15)
        h.control_state(EXPORT, ready, False)
        var label = String("PNG  ", self.raster.pixels(self.page.width), "×", self.raster.pixels(self.page.height))
        h.button(PNG, left+half, y+4*step, half-6, row, label, "", h.STYLE_TOOL, ACCENT, CHROME, 13)
        h.control_state(PNG, ready, False)

    def cached_range(mut self, first: Int, stop: Int, count: Int, image: Int,
                     appendable: Bool, inside_group: Bool = False):
        # Append display-only prefix ordinals after committed slots in the existing
        # active-layer image. The mutable tail includes every correctable sample.
        var separate = self.studio.layers[self.studio.current_layer].style.opacity < 100
        var live_image = AUXILIARY_IMAGE if separate else PRIMARY_IMAGE
        var stable = 0
        if (image == live_image and len(self.studio.live.points) > BATCH_THRESHOLD
                and self.studio.active and self.studio.layers[self.studio.current_layer].style.visible
                and self.studio.layers[self.studio.current_layer].style.opacity > 0 and self.preset != FILL_PRESET
                and self.studio.color & 255 == 255):
            stable = max(0, len(self.studio.live.points)-LIVE_PREFIX_MARGIN)//LIVE_PREFIX_CHUNK*LIVE_PREFIX_CHUNK
        if image != PRIMARY_IMAGE and count == 0 and stable == 0:
            return
        var promoting = self.prefix.slot >= 0 and image == self.prefix.image
        var cache_count = self.prefix.expected+1+stable if promoting else count+stable
        var skip: Int
        if image == PRIMARY_IMAGE:
            skip = h.begin_ink_layer(self.layer_epoch, cache_count)
        elif image == AUXILIARY_IMAGE:
            skip = h.begin_active_ink_layer(self.layer_epoch, cache_count)
        else:
            skip = h.begin_upper_ink_layer(self.layer_epoch, cache_count)
        var promoted = promoting and skip == self.prefix.expected
        var done: Int
        if promoting and skip > 0 and not promoted:
            # Unrecognized prefix. Close the update and redraw from the model.
            if image == PRIMARY_IMAGE:
                _ = h.end_ink_layer(0)
            else:
                _ = h.end_active_ink_layer(0)
            self.invalidate_prefix()
            _ = self.paint_range(first, stop, 0, False, inside_group, finish=count)
            return
        if promoted:
            ref mark = self.studio.marks[self.prefix.slot]
            self.page.display_tail(mark.points, mark.color, self.prefix.points)
            done = count
        else:
            done = self.paint_range(first, stop, min(count, max(0, skip)), skip >= 0, inside_group, finish=count)
        if promoting:
            self.prefix.slot = -1
            self.prefix.points = 0
        if skip >= 0:
            var completed = done
            if done == count and stable > 0:
                var prefix_from = 0 if promoting else max(0, skip-count)
                while prefix_from < stable:
                    var prefix_stop = min(stable, prefix_from+LIVE_PREFIX_CHUNK)
                    self.page.preview_prefix(self.studio.live, self.studio.color, prefix_from, prefix_stop)
                    prefix_from = prefix_stop
                completed = count+stable
                self.prefix = InkPrefix(self.layer_epoch, self.studio.revision, image,
                                        self.studio.current_layer, -1, stable, completed)
                self.live_prefix_from = stable
            if promoted:
                completed = cache_count
            var ok: Bool
            if image == PRIMARY_IMAGE:
                ok = h.end_ink_layer(completed)
            elif image == AUXILIARY_IMAGE:
                ok = h.end_active_ink_layer(completed)
            else:
                ok = h.end_upper_ink_layer(completed)
            if ok and promoted:
                # Convert virtual segment ordinals back to committed mark count.
                if not h.relabel_ink_layer(image, self.layer_epoch, completed, count+stable):
                    self.layer_epoch += 1
            if not ok:
                if image == live_image:
                    self.live_prefix_from = 0
                done = self.paint_range(first, stop, 0, False, inside_group, finish=count)
        if done < count:
            self.pending_total += count
            self.pending_from += done
            if appendable:
                # Keep new commits visible while the earlier marks refine.
                # Overlay inside the same opacity group, never over a duplicate.
                if self.overlay_start and self.overlay_start < count:
                    _ = self.paint_range(first, stop, max(done, self.overlay_start), False, inside_group, finish=count)
                else:
                    self.overlay_start = count
        elif appendable:
            self.overlay_start = 0

    def expensive_upper_stack(self, first: Int) -> Bool:
        # Probe once per camera or content change. This only selects a paint
        # strategy. A miss never discards artwork from the actual draw pass.
        var needed = UPPER_CACHE_THRESHOLD
        var remaining = UPPER_PROBE_LIMIT
        for i in range(first, len(self.studio.layers)):
            ref layer = self.studio.layers[i]
            var n = len(layer.slots)
            if not layer.style.visible or not n:
                continue
            if n <= layer.visibility.count() and not layer.visibility.prefix_overlaps(self.viewport):
                continue
            var cursor = VisibilityCursor(layer.visibility, self.viewport, min(n, remaining))
            try:
                while True:
                    var pos = cursor.next(layer.visibility)
                    if pos < 0:
                        break
                    if not self.studio.marks[layer.slots[pos]].hidden:
                        needed -= 1
                        if needed <= 0:
                            return True
            except:
                return False
            remaining -= cursor.position
            if remaining <= 0:
                break
        return False

    def invalidate_prefix(mut self):
        self.prefix.slot = -1
        self.prefix.points = 0
        self.layer_epoch += 1

    def paint(mut self, dt: Float32):
        # A slow callback may include a missed frame. Keep the budget fixed.
        # A zero-delta startup tick still uses the small fixed point limit.
        self.interactive_paint = (self.shape.active or self.pen.active or self.studio.active
            or self.eraser.active or self.nodes.active or self.selection.active or self.camera.navigating)
        var quantum = INTERACTIVE_NS if self.interactive_paint else IDLE_NS
        self.paint_deadline = Int(perf_counter_ns()) + quantum if dt > 0 else 0
        if self.prefix.slot >= 0 and (
            self.prefix.epoch != self.layer_epoch or self.prefix.revision != self.studio.revision
            or self.prefix.layer != self.studio.current_layer or self.prefix.slot >= len(self.studio.marks)
        ):
            self.invalidate_prefix()
        self.live_prefix_from = 0
        var index = self.studio.current_layer
        var style = self.studio.layers[index].style
        var separate = style.visible and style.opacity < 100
        var stop = index if separate else index+1
        var count = 0
        for i in range(stop):
            count += len(self.studio.layers[i].slots)
        self.pending_total = 0
        self.pending_from = 0
        if self.pending_epoch != self.layer_epoch:
            self.overlay_start = 0
            self.pending_epoch = self.layer_epoch
            self.cache_upper = self.expensive_upper_stack(index+1)
        # Bake recent ink before adding a live prefix to the same image.
        var flush = (self.studio.active and len(self.studio.live.points) > BATCH_THRESHOLD
                     and self.preset != FILL_PRESET and self.studio.color & 255 == 255)
        var tail = self.recent.prepare(self.studio, self.layer_epoch, flush)
        var boundary = len(self.studio.layers[index].slots)-tail
        if not separate:
            count -= tail
        self.cached_range(0, stop, count, PRIMARY_IMAGE, not separate)
        if separate:
            h.begin_ink_opacity(style.opacity)
            self.cached_range(index, index+1, boundary, AUXILIARY_IMAGE, True, True)
        if tail:
            _ = self.paint_range(index, index+1, boundary, False, separate)
        if self.studio.active and style.visible:
            self.page.preview(self.studio.live, self.studio.color, self.preset == FILL_PRESET, self.live_prefix_from)
        if self.shape.active and style.visible:
            self.shape.preview(self.page.x, self.page.y, self.page.scale, self.studio.color, self.studio.diameter)
        if separate:
            h.end_ink_opacity()
        if not self.cache_upper:
            _ = self.paint_range(index+1, len(self.studio.layers), 0)
        else:
            # No opacity group surrounds these layers. Composite them over
            # live ink, preserving each layer's own group and paint order.
            var upper_count = 0
            for upper in range(index+1, len(self.studio.layers)):
                upper_count += len(self.studio.layers[upper].slots)
            self.cached_range(index+1, len(self.studio.layers), upper_count,
                              OVERLAY_IMAGE if separate else AUXILIARY_IMAGE, False)

    def brush_controls(self, left: Float32, bottom: Float32, rail: Float32, idle: Bool):
        var y = bottom-98
        var lift = Float32(50 if self.compact_brushes else 0)
        h.rect(left-8, y-8-lift, rail+16, 120+lift, 14, CHROME)
        for i in range(len(self.presets)):
            # On narrow phones, keep the four nibs together above construction tools.
            var second = self.compact_brushes and i >= FILL_PRESET
            var start = FILL_PRESET if second else 0
            var stop = FILL_PRESET if self.compact_brushes and not second else len(self.presets)
            var step = (rail+4)/Float32(stop-start)
            var row = y if second else y-lift
            var chosen = i == self.preset
            var bg = ACCENT if chosen else PANEL
            var fg = CHROME if chosen else PAPER
            h.button(Int32(PRESET+i), left+step*Float32(i-start), row, step-4, 44, self.presets[i].name,
                     "", h.STYLE_TOOL, bg, fg, 14)
            h.control_state(Int32(PRESET+i), idle, chosen)
        var amount = String("Smooth ", Int(self.studio.smooth*100 + 0.5), "%")
        h.text(4, left+8, y+50, 116, 44, amount, 14, weight=h.WEIGHT_BOLD, color=PAPER)
        h.slider(SMOOTH, left+128, y+50, max(Float32(20), rail-238), 44,
                 "Smoothing", Float32(self.studio.smooth), ACCENT, PANEL)
        h.control_state(SMOOTH, idle, False)
        h.button(SNAP, left+rail-96, y+50, 44, 44, "Snap to anchors and centers", icons.TARGET,
                 h.STYLE_TOOL, ACCENT if self.guides.enabled else PANEL, CHROME if self.guides.enabled else PAPER, 14)
        h.control_state(SNAP, idle, self.guides.enabled)
        h.button(FOCUS, left+rail-44, y+50, 44, 44, "Hide tools", icons.EXPAND,
                 h.STYLE_TOOL, PANEL, PAPER, 14)
        h.control_state(FOCUS, idle and self.journal.writable(), False)

    def choose_brush(mut self, next_index: Int):
        self.presets[self.preset].color = self.studio.color
        self.presets[self.preset].diameter = self.studio.diameter
        self.presets[self.preset].smooth = self.studio.smooth
        self.preset = next_index
        self.studio.color = self.presets[next_index].color
        self.studio.diameter = self.presets[next_index].diameter
        self.studio.smooth = self.presets[next_index].smooth
        self.studio.tip = self.presets[next_index].tip
        self.eraser.selected = False
        self.nodes = Nodes()

    def below_panel(self, y: Float32) -> Bool:
        return ((self.file_menu and y >= room.file_layout(self.paper_top, self.paper_bottom).top)
                or (not self.focused and self.selected_slot() >= 0 and y >= self.paper_bottom-52)
                or (self.showing_layers and y >= self.paper_bottom-52)
                or (self.showing_brushes and y >= self.paper_bottom-Float32(156 if self.compact_brushes else 106))
                or (self.preset == SHAPE_PRESET and not self.focused and not self.nodes.selected
                    and not self.eraser.selected and y >= self.paper_bottom-55))

    def layer_controls(self, left: Float32, bottom: Float32, rail: Float32, idle: Bool):
        var index = self.studio.current_layer
        var n = len(self.studio.layers)
        var style = self.studio.layers[index].style
        var y = bottom-44
        h.rect(left-8, y-8, rail+16, 112, 12, CHROME)
        h.button(LAYER_DOWN, left, y, 50, 44, "↓", "", h.STYLE_TOOL, PANEL, PAPER, 14)
        h.control_state(LAYER_DOWN, idle and index > 0, False)
        h.button(LAYER_UP, left+54, y, 50, 44, "↑", "", h.STYLE_TOOL, PANEL, PAPER, 14)
        h.control_state(LAYER_UP, idle and index+1 < n, False)
        var title = String("Layer ", index+1, " of ", n)
        h.text(3, left+116, y, rail-202, 44, title, 14, weight=h.WEIGHT_BOLD, color=PAPER)
        h.button(NEW_LAYER, left+rail-78, y, 78, 44, "+ Layer", "", h.STYLE_TOOL, ACCENT, CHROME, 14)
        h.control_state(NEW_LAYER, idle and self.journal.writable() and n < MAX_LAYERS, False)
        var step = (rail+4)/3
        var show = String("Hide") if style.visible else String("Show")
        var lock = String("Unlock") if style.locked else String("Lock")
        var opacity = String("Opacity ", style.opacity, "%")
        h.button(VISIBILITY, left, y+50, step-4, 44, show, "", h.STYLE_TOOL, PANEL, PAPER, 14)
        h.control_state(VISIBILITY, idle and self.journal.writable(), not style.visible)
        h.button(LOCK, left+step, y+50, step-4, 44, lock, "", h.STYLE_TOOL, PANEL, PAPER, 14)
        h.control_state(LOCK, idle and self.journal.writable(), style.locked)
        h.button(OPACITY, left+2*step, y+50, step-4, 44, opacity, "", h.STYLE_TOOL, PANEL, PAPER, 14)
        h.control_state(OPACITY, idle and self.journal.writable(), False)

    def layer_action(mut self, id: Int32):
        self.nodes.slot = -1
        var index = self.studio.current_layer
        var style = self.studio.layers[index].style
        if id == LAYERS:
            self.showing_brushes = False
            self.showing_layers = not self.showing_layers
            return
        if id == LAYER_UP or id == LAYER_DOWN:
            var next_index = index + (1 if id == LAYER_UP else -1)
            if 0 <= next_index < len(self.studio.layers):
                if self.export_job.editable:
                    self.export_job.cancel()
                self.studio.current_layer = next_index
                self.layer_epoch += 1
            return
        if id == NEW_LAYER:
            index = len(self.studio.layers)
            style = LayerStyle(True, False, 100)
        elif id == VISIBILITY:
            style.visible = not style.visible
        elif id == LOCK:
            style.locked = not style.locked
        elif id == OPACITY:
            style.opacity = 50 if style.opacity == 100 else (25 if style.opacity == 50 else 100)
        if self.journal.admit(log.STYLE_BYTES) and self.studio.change_layer(index, style):
            self.layer_epoch += 1
            self.journal.layer(index, style, self.page.width, self.page.height)
            self.status = "Moxi Ink"

    def handles(mut self, right: Float32):
        var delta = self.studio.offset(self.nodes.slot)
        var row = Int(self.studio.marks[self.nodes.slot].curve)
        if row >= 0:
            anchors(self.studio.curves[row],self.nodes.vertex,
                    self.page.x+Float32(delta.x)*self.page.scale,
                    self.page.y+Float32(delta.y)*self.page.scale,self.page.scale)
            return
        ref points = self.studio.marks[self.nodes.slot].points
        var last_x = Float32(-10000)
        var last_y = last_x
        for i in range(0, len(points), max(1, len(points)//512)):
            var x = self.page.px(delta.apply(points[i]))
            var y = self.page.py(delta.apply(points[i]))
            if (x-last_x)*(x-last_x)+(y-last_y)*(y-last_y) >= 18*18:
                h.stroke_ellipse(x-3, y-3, 6, 6, 3, PAPER)
                h.stroke_ellipse(x-3, y-3, 6, 6, 1.5, 0x2059CDFF)
                last_x = x
                last_y = y
        var v = delta.apply(points[self.nodes.vertex])
        var cx = self.page.px(v)
        var cy = self.page.py(v)
        if not self.nodes.active or not self.nodes.resizing:
            self.nodes.direction = -1 if cx+GRIP_OFFSET+12 > right else 1
        var gx = cx+Float32(self.nodes.direction)*GRIP_OFFSET
        if self.studio.marks[self.nodes.slot].filled:
            h.stroke_ellipse(cx-7, cy-7, 14, 14, 5, PAPER)
            h.stroke_ellipse(cx-7, cy-7, 14, 14, 3, 0x2059CDFF)
            return
        h.line(cx, cy, gx, cy, 3, PAPER)
        h.line(cx, cy, gx, cy, 1.5, 0x2059CDFF)
        h.stroke_ellipse(cx-7, cy-7, 14, 14, 5, PAPER)
        h.stroke_ellipse(cx-7, cy-7, 14, 14, 3, 0x2059CDFF)
        h.rect(gx-9, cy-9, 18, 18, 4, CHROME)
        h.rect(gx-7, cy-7, 14, 14, 3, ACCENT)

    def move_node(mut self, sample: InkSample, end: Bool):
        var aligned = self.guides.drag(self.studio, self.nodes, sample)
        if self.nodes.drag(self.studio, aligned):
            self.layer_epoch += 1
        if end and self.nodes.moved and self.nodes.slot >= 0:
            var curve = self.studio.marks[self.nodes.slot].curve >= 0
            if not self.journal.admit(log.KNOT_BYTES if curve else log.POINT_BYTES):
                self.nodes.cancel(self.studio)
                self.layer_epoch += 1
                return
        if end and self.nodes.finish(self.studio):
            if self.studio.marks[self.nodes.slot].curve >= 0:
                self.journal.knot(self.studio.knot_edits[self.studio.knot_cursor-1])
            else:
                self.journal.point(self.studio.edits[self.studio.edit_cursor-1])
        elif end and self.nodes.moved:
            # Cancelled or rejected drags must drop any cached preview.
            self.layer_epoch += 1

    def busy(self) -> Bool:
        return (self.shape.active or self.pen.active or self.studio.active or self.eraser.active
                or self.nodes.active or self.selection.active or Bool(self.tracing) or Bool(self.matching) or Bool(self.transform_draft))

    def select_to(mut self, point: InkSample, end: Bool):
        self.selection.drag(point, end)
        if end and self.selection.finish(self.studio, self.journal):
            self.layer_epoch += 1

    def cancel(mut self):
        self.transform_draft = None
        self.repeating = None
        self.tracing = None
        self.matching = None
        if self.shape.active:
            self.shape.cancel()
        if self.pen.active:
            self.pen.back()
        if self.selection.active:
            self.selection.cancel()
        if self.nodes.active:
            self.nodes.cancel(self.studio)
            self.layer_epoch += 1
        if self.eraser.active:
            self.eraser.cancel(self.studio)
            self.layer_epoch += 1
        if self.studio.active:
            self.cancel_live()

    def begin(mut self, sample: InkSample, inverted: Bool = False) -> Bool:
        if not self.journal.writable() or self.busy() or not sample.valid() or not self.studio.editable(self.studio.current_layer):
            return False
        # Erasing and node drags mutate the preview before the history
        # revision changes. Never let a staged export observe that preview.
        if inverted or self.nodes.selected or self.eraser.selected:
            self.export_job.cancel()
            self.raster.cancel()
        if not inverted and self.selection.enabled:
            self.selection.begin(sample, Float64(self.page.scale))
            if not self.selection.moving:
                self.selection_color = 0
            return True
        if not inverted and self.nodes.selected:
            self.guides.showing = False
            self.nodes.begin(self.studio, sample, Float64(self.page.scale))
            self.selection_color = 0
            return True
        if not inverted and not self.eraser.selected:
            if self.preset == SHAPE_PRESET:
                self.showing_brushes = False
                self.showing_layers = False
                var corner = self.guides.target(self.studio, sample, Float64(self.page.scale))
                return len(self.studio.marks) < log.MAX_MARKS and self.shape.begin(corner)
            if self.preset == PEN_PRESET:
                self.showing_brushes = False
                self.showing_layers = False
                var target = self.guides.target(self.studio, sample, Float64(self.page.scale))
                return len(self.studio.marks) < log.MAX_MARKS and self.pen.begin(target, Float64(self.page.scale))
            return len(self.studio.marks) < log.MAX_MARKS and self.studio.start(sample)
        var radius = max(Float64(6), self.studio.diameter/2)/Float64(self.page.scale)
        if self.eraser.begin(self.studio, sample, radius):
            self.layer_epoch += 1
        return self.eraser.active

    def shape_to(mut self, sample: InkSample, end: Bool):
        try:
            var corner = self.guides.target(self.studio, sample, Float64(self.page.scale))
            self.shape.update(corner, self.page.scale)
            if end:
                self.shape.active = False
                if self.shape.path.count() >= 2:
                    var path = self.shape.path^
                    self.shape.path = BezierPath()
                    if not self.journal.admit_curve(path):
                        return
                    self.studio.append_curve(path^, self.studio.color, self.studio.diameter,
                                             self.studio.current_layer, filled=self.shape.filled)
                    self.journal.mark(self.studio, self.page.width, self.page.height)
                    self.status = "Moxi Ink"
        except:
            self.shape.cancel()
            self.status = "Shape could not be added"

    def pen_to(mut self, sample: InkSample, end: Bool):
        self.pen.drag(self.guides.adjusted(sample), Float64(self.page.scale))
        if end:
            self.pen.active = False
            if self.pen.closing:
                self.pen.closing = False
                self.finish_path(True)

    def finish_path(mut self, closed: Bool, filled: Bool = False):
        if self.pen.draft.count() < 2 or not self.journal.writable():
            return
        # Keep the original draft until the bounded spatial representation fits.
        var path = BezierPath()
        path._knots = self.pen.draft._knots.copy()
        if closed:
            connect(path,path.count()-1)
            path.set_closed(True)
        try:
            if not self.journal.admit_curve(path):
                return
            self.studio.append_curve(path^, self.studio.color, self.studio.diameter,
                                     self.studio.current_layer, filled=filled)
            self.journal.mark(self.studio, self.page.width, self.page.height)
            self.pen = Pen()
            self.status = "Moxi Ink"
        except:
            self.status = "Check the shape · Try Back"

    def sweep(mut self, sample: InkSample, end: Bool):
        if self.eraser.sweep(self.studio, sample):
            self.layer_epoch += 1
        if end and self.eraser.pending:
            self.eraser.seal(self.studio)
        elif end and self.eraser.active:
            self.finish_erase()

    def finish_erase(mut self):
        if not self.journal.admit_erase(len(self.eraser.hits)):
            self.eraser.cancel(self.studio)
            self.layer_epoch += 1
            return
        self.journal.erase(self.eraser.hits)
        self.eraser.finish(self.studio)

    def stroke_full(self) -> Bool:
        # Stop before the next vertex would make the entire mark unsavable.
        # Keep the stroke cancellable until lift, including late corrections.
        return (self.studio.active and
                len(self.studio.live.samples) >= log.mark_capacity(self.studio.current_layer))

    def cancel_live(mut self):
        if self.prefix.points:
            self.invalidate_prefix()
        self.studio.cancel()
        self.studio.live = LiveInk()

    def commit(mut self):
        var filled = self.preset == FILL_PRESET
        if filled:
            # A tap places an editable spot. A sweep encloses the traced
            # region, with implicit closure shared by the renderer and SVG.
            ref points = self.studio.live.points
            var center = points[0]
            var tap = True
            for p in points:
                var dx = p.x-center.x
                var dy = p.y-center.y
                if (dx*dx+dy*dy)*Float64(self.page.scale)**2 > 4:
                    tap = False
                    break
            if tap:
                points.clear()
                for i in range(32):
                    var angle = Float64(i)*0.19634954084936207
                    points.append(InkVertex(center.x+cos(angle)*center.width/2,
                                            center.y+sin(angle)*center.width/2, 1))
            if not fill_valid(points):
                self.cancel_live()
                self.status = "Trace an area"
                return
        if not self.journal.admit_mark(len(self.studio.live.points), self.studio.current_layer):
            self.cancel_live()
            return
        var slot = len(self.studio.marks)
        self.studio.commit(filled)
        if self.prefix.points:
            if (self.prefix.slot < 0 and self.live_prefix_from == self.prefix.points
                    and self.prefix.epoch == self.layer_epoch and not filled
                    and self.prefix.layer == self.studio.current_layer
                    and len(self.studio.marks) == slot+1):
                self.prefix.slot = slot
                self.prefix.revision = self.studio.revision
            else:
                self.invalidate_prefix()
        self.journal.mark(self.studio, self.page.width, self.page.height)

    def selected_slot(self) -> Int:
        if not self.nodes.selected:
            return -1
        if self.selection.enabled:
            if self.selection.pending or not len(self.selection.result.slots):
                return -1
            return self.selection.result.slots[0]
        return self.nodes.slot

    @staticmethod
    def delete_slots(mut studio: Studio, mut journal: log.Recovery, slots: List[Int]) -> Bool:
        var last = -1
        for i in slots:
            if i <= last or not studio.can_touch(i):
                return False
            last = i
        if last < 0 or not journal.admit_erase(len(slots)):
            return False
        for i in slots:
            studio.marks[i].hidden = True
        studio.finish_erase(slots)
        journal.erase(slots)
        return True

    def begin_match(mut self):
        var slot = self.selected_slot()
        if slot < 0 or not self.studio.can_touch(slot):
            return
        try:
            self.matching = SamePaintScan(self.studio, self.studio.marks[slot].color, self.layer_epoch)
        except:
            self.status = "Cannot match this color"

    def advance_match(mut self):
        # Input is modal until publication. Reset/open replaces the entire App,
        # so no scan survives a document change, even at the same revision.
        try:
            if not self.matching.value().advance(self.studio, self.layer_epoch):
                return
            var result = self.matching.value().take_result(self.studio, self.layer_epoch)
            self.selection.clear()
            self.nodes = Nodes()
            self.nodes.selected = True
            self.selection.enabled = True
            self.selection.rectangular = True
            self.selection.result = result^
            self.selection_color = 0
            self.status = "Moxi Ink"
        except:
            self.status = "Color selection cancelled"
        self.matching = None

    def begin_trace(mut self):
        var slot = self.selected_slot()
        if (slot < 0 or self.selection.enabled or not self.journal.writable()
                or len(self.studio.marks) >= log.MAX_MARKS):
            return
        try:
            self.tracing = TraceCopy(self.studio, slot, self.nodes.vertex, Float64(self.page.scale))
        except:
            self.status = "Choose a freehand line"

    def advance_trace(mut self):
        try:
            if not self.tracing.value().advance(self.studio):
                return
            var fitted = self.tracing.value().prepare(self.studio)
            if not self.journal.admit_curve(fitted.path):
                self.tracing = None
                return
            var anchor = fitted^.publish(self.studio)
            self.journal.mark(self.studio, self.page.width, self.page.height)
            self.nodes = Nodes()
            self.nodes.selected = True
            self.nodes.slot = len(self.studio.marks)-1
            self.nodes.vertex = anchor
            ref path = self.studio.curves[len(self.studio.curves)-1]
            self.nodes.knot = path._knots[anchor]
            self.selection_color = 0
            self.status = String("Pen copy · ", path.count(), " nodes")
        except:
            self.status = "Unable to fit stroke"
        self.tracing = None

    def open_transform(mut self):
        var target = self.selected_slot()
        if target < 0 or not self.journal.writable():
            return
        try:
            var slots = List[Int]()
            if self.selection.enabled:
                if len(self.selection.result.slots) > replica.COPY_MARKS:
                    raise Error("Too many marks")
                slots = self.selection.result.slots.copy()
            else:
                slots.append(target)
            self.transform_draft = tp.TransformPanel(self.studio, slots^)
            self.status = "Moxi Ink"
        except:
            self.status = "Select fewer marks"

    def apply_transform(mut self):
        if not self.transform_draft or not self.journal.writable():
            return
        try:
            ref draft = self.transform_draft.value()
            if draft.revision != self.studio.revision:
                raise Error("Selection changed")
            if draft.radial:
                self.repeating = RadialDraft(self.studio, draft.slots, draft.total,
                                             Float64(self.page.width), Float64(self.page.height))
                return
            var matrix = draft.matrix()
            if matrix.identity():
                return
            var copied = transform.stage_transform(self.studio, draft.slots, matrix)
            var data = transform.encode_transform(copied, self.studio.current_layer)
            self.publish_copy(copied^, data^)
        except:
            self.status = "Copy failed · Select less"
        self.transform_draft = None
        self.repeating = None

    def advance_radial(mut self):
        try:
            if not self.journal.writable():
                raise Error("Journal unavailable")
            ref job = self.repeating.value()
            if not job.advance(self.studio):
                return
            var copies = job.take(self.studio)
            var data = transform.encode_transform(copies, self.studio.current_layer)
            self.publish_copy(copies^, data^)
        except:
            self.status = "Repeat failed · Select less"
        self.repeating = None
        self.transform_draft = None

    def publish_copy(mut self, var copied: Studio, var data: List[UInt8]) raises:
        var layer = self.studio.current_layer
        var first = len(self.studio.marks)
        if not self.journal.admit(len(data)):
            return
        self.studio.append_group(copied^, layer)
        self.journal.write(data^)
        self.selection.clear()
        self.nodes = Nodes()
        self.nodes.selected = True
        self.selection.enabled = True
        self.selection.rectangular = True
        for i in range(first, len(self.studio.marks)):
            self.selection.result.slots.append(i)
            self.selection.result.bounds = self.selection.result.bounds.union(self.studio.bounds(i))
        self.selection_color = 0
        self.status = "Moxi Ink"

    def repeat_selection(mut self, kind: replica.Repeat):
        var slot = self.selected_slot()
        if slot < 0 or not self.journal.writable():
            return
        var layer = self.studio.current_layer
        var w = Float64(self.page.width)
        var hgt = Float64(self.page.height)
        var step = 16.0/Float64(self.page.scale)
        try:
            var copied: Studio
            if self.selection.enabled:
                copied = replica.stage_copies(self.studio, self.selection.result.slots, kind, w, hgt, step)
            else:
                var one = List[Int]()
                one.append(slot)
                copied = replica.stage_copies(self.studio, one, kind, w, hgt, step)
            var data = replica.encode(copied, layer)
            self.publish_copy(copied^, data^)
        except:
            self.status = "Copy failed · Select less"

    def delete_selection(mut self):
        var target = self.selected_slot()
        if target < 0 or not self.journal.writable():
            return
        var changed: Bool
        if self.selection.enabled:
            changed = Self.delete_slots(self.studio, self.journal, self.selection.result.slots)
        else:
            var one = List[Int]()
            one.append(target)
            changed = Self.delete_slots(self.studio, self.journal, one)
        if changed:
            self.layer_epoch += 1
            self.selection.clear()
            self.nodes.slot = -1
            self.selection_color = 0
            self.status = "Moxi Ink"

    def apply_color(mut self):
        var target = self.selected_slot()
        if target < 0 or not self.selection_color or not self.journal.writable():
            return
        var changed: Bool
        if self.selection.enabled:
            changed = self.journal.recolor(self.studio, self.selection.result.slots, self.selection_color)
        else:
            var one = List[Int]()
            one.append(target)
            changed = self.journal.recolor(self.studio, one, self.selection_color)
        if changed:
            self.layer_epoch += 1
            self.selection_color = 0
            self.status = "Moxi Ink"
        else:
            self.status = "Color unchanged"

    def action(mut self, id: Int32, x: Float32):
        if self.busy() or self.camera.navigating:
            return
        if self.pen.draft.count():
            if id == PEN_CANCEL:
                self.pen = Pen()
            elif id == PEN_BACK or id == UNDO:
                self.pen.back()
            elif id == PEN_CLOSE or id == PEN_FINISH or id == PEN_FILL:
                self.finish_path(id != PEN_FINISH, id == PEN_FILL)
            return
        if not self.journal.writable() and (id == UNDO or id == REDO or id == NEW_LAYER
                                            or id == LOCK or id == VISIBILITY or id == OPACITY):
            return
        if id == tp.SHOW:
            self.open_transform()
            return
        if id == SAME_RGB:
            self.begin_match()
            return
        if id == PEN_COPY:
            self.begin_trace()
            return
        if id == SELECTION_WELL:
            if self.selected_slot() >= 0 and x >= 0 and x <= 16777215:
                self.selection_color = (UInt32(x) << 8) | 255
            return
        if DUPLICATE <= Int(id) <= MIRROR_Y:
            self.repeat_selection(replica.Repeat(Int(id)-DUPLICATE))
            return
        if id == DELETE_SELECTION:
            self.delete_selection()
            return
        if id == APPLY_COLOR:
            self.apply_color()
            return
        if (id == EDIT or id == LASSO or id == BOX_SELECT or id == POINTS or id == UNDO or id == REDO
                or LAYERS <= Int(id) <= OPACITY):
            self.selection_color = 0
        if id == INSERT_NODE:
            var slot = self.nodes.slot
            if not self.journal.writable() or not self.nodes.selected or not 0 <= slot < len(self.studio.marks):
                return
            var row = Int(self.studio.marks[slot].curve)
            if row < 0:
                return
            # Split the outgoing segment, or the preceding one at an open end.
            var segment = min(self.nodes.vertex, self.studio.curves[row].segment_count()-1)
            if not self.journal.admit(log.SPLIT_BYTES):
                return
            if self.studio.split_segment(slot, segment):
                self.journal.split(slot, segment)
                self.nodes.vertex = segment+1
                self.nodes.knot = self.studio.curves[row]._knots[segment+1]
                self.layer_epoch += 1
            else:
                self.status = "Cannot insert another node"
            return
        if id == FILES:
            if self.raster.active() or self.export_job.active():
                self.raster.cancel()
                self.export_job.cancel()
            elif files.hosted_file_export_status() != files.FILE_EXPORT_PENDING:
                self.file_menu = not self.file_menu
                self.showing_layers = False
                self.showing_brushes = False
            return
        if id == PNG_SCALE and self.file_menu:
            self.raster.scale = 1 if self.raster.scale == 4 else 2*self.raster.scale
            return
        self.file_menu = False
        if id == COPY:
            if (self.journal.status != log.WAITING and self.journal.status != log.SAVING
                    and not self.export_job.active() and not self.raster.active()):
                docs.save_copy()
            return
        if id == LIBRARY or id == IMPORT:
            if (self.journal.status == log.READY or self.journal.status == log.READ_ONLY) and not (
                    self.export_job.active() or self.raster.active()):
                if id == IMPORT:
                    docs.choose_import()
                else:
                    docs.show_library()
            return
        if id == PNG and self.studio.visible_count() > 0:
            if not self.raster.begin(self.page.width, self.page.height, self.studio.revision):
                self.status = "PNG unavailable"
            return
        if id == FOCUS and self.journal.writable():
            self.focused = not self.focused
            self.showing_layers = False
            self.showing_brushes = False
            return
        if (id == BRUSHES or id == EDIT or id == ERASE or id == POINTS or id == LASSO or id == BOX_SELECT
                or PRESET <= Int(id) < PRESET+len(self.presets) or SWATCH <= Int(id) < SWATCH+SWATCH_COUNT):
            self.selection.clear()
            self.selection.enabled = id == LASSO or id == BOX_SELECT
            self.selection.rectangular = id == BOX_SELECT
        if id == POINTS or id == LASSO or id == BOX_SELECT:
            self.nodes = Nodes()
            self.nodes.selected = True
            self.eraser.selected = False
            self.showing_layers = False
            self.showing_brushes = False
        elif LAYERS <= Int(id) <= OPACITY:
            self.selection.clear()
            self.layer_action(id)
        elif id == BRUSHES:
            self.showing_layers = False
            self.showing_brushes = not self.showing_brushes and not self.eraser.selected and not self.nodes.selected
            self.choose_brush(self.preset)
        elif id == SNAP:
            self.guides.enabled = not self.guides.enabled
            self.status = "Snap on" if self.guides.enabled else "Moxi Ink"
        elif id == SMOOTH:
            self.studio.smooth = Float64(h.clamp(x, 0, 1))
        elif PRESET <= Int(id) < PRESET+len(self.presets):
            self.choose_brush(Int(id)-PRESET)
            if self.preset == PEN_PRESET or self.preset == SHAPE_PRESET:
                self.showing_brushes = False
        elif SHAPE_FIRST <= Int(id) <= SHAPE_FILL:
            self.shape.action(Int(id))
        elif id == ZOOM:
            self.camera.toggle()
        elif id == EDIT:
            self.showing_layers = False
            self.showing_brushes = False
            self.nodes.selected = not self.nodes.selected
            self.nodes.slot = -1
            self.eraser.selected = False
        elif id == ERASE:
            self.showing_layers = False
            self.showing_brushes = False
            self.nodes = Nodes()
            self.eraser.selected = not self.eraser.selected
        elif id == UNDO and self.studio.cursor:
            if not self.journal.admit(log.HISTORY_BYTES):
                return
            self.selection.clear()
            self.nodes.slot = -1
            var retained = self.prefix.points == 0 and self.recent.retains(self.studio, self.layer_epoch, False)
            self.studio.undo()
            if not retained:
                self.layer_epoch += 1
            self.journal.history(log.UNDO_RECORD)
        elif id == REDO and self.studio.can_redo():
            if not self.journal.admit(log.HISTORY_BYTES):
                return
            self.selection.clear()
            self.nodes.slot = -1
            var retained = self.prefix.points == 0 and self.recent.retains(self.studio, self.layer_epoch, True)
            self.studio.redo()
            if not retained:
                self.layer_epoch += 1
            self.journal.history(log.REDO_RECORD)
        elif id == SIZE:
            self.studio.diameter = 1 + Float64(h.clamp(x, 0, 1))*23
        elif id == COLOR_WELL:
            if x >= 0 and x <= 16777215:
                self.nodes = Nodes()
                self.eraser.selected = False
                self.studio.color = (UInt32(x) << 8) | 255
        elif id >= SWATCH and id < SWATCH + SWATCH_COUNT:
            self.eraser.selected = False
            self.nodes = Nodes()
            self.studio.color = pigment(Int(id)-SWATCH)
        elif (id == EDITABLE or (id == EXPORT and self.studio.visible_count() > 0)) and not self.raster.active():
            if self.export_job.active():
                self.export_job.cancel()
            elif not self.export_job.begin(self.studio, self.page.width, self.page.height, id == EDITABLE):
                self.status = "Export failed · Check storage"
            else:
                _ = self.export_job.advance(self.studio)

    def dismissible(self) -> Bool:
        return (self.file_menu or self.showing_layers or self.showing_brushes
                or self.focused or self.nodes.selected or self.pen.draft.count() > 0)

    def shortcut(mut self, key: Int32):
        if self.busy() or self.camera.navigating:
            return
        if key == shortcuts.KEY_ESCAPE:
            if self.pen.draft.count():
                self.action(PEN_CANCEL, 0)
            elif self.file_menu:
                self.file_menu = False
            elif self.showing_layers or self.showing_brushes:
                self.showing_layers = False
                self.showing_brushes = False
            elif self.focused:
                self.focused = False
            elif self.nodes.selected:
                self.action(EDIT, 0)
        elif key == shortcuts.KEY_PEN:
            self.action(Int32(PRESET+PEN_PRESET), 0)
            self.showing_layers = False
        elif key == shortcuts.KEY_BOX:
            self.action(BOX_SELECT, 0)
        elif key == shortcuts.KEY_DELETE:
            self.action(DELETE_SELECTION, 0)
        elif key == shortcuts.KEY_DUPLICATE:
            self.action(DUPLICATE, 0)
        elif key == shortcuts.KEY_UNDO:
            self.action(UNDO, 0)
        elif key == shortcuts.KEY_REDO:
            self.action(REDO, 0)
        elif key == shortcuts.KEY_BRUSH:
            self.action(Int32(PRESET+self.preset), 0)
            self.showing_brushes = False
            self.showing_layers = False
        elif key == shortcuts.KEY_ERASER:
            if not self.eraser.selected:
                self.action(ERASE, 0)
        elif key == shortcuts.KEY_NODES:
            self.action(POINTS, 0)
        elif key == shortcuts.KEY_FIT:
            self.camera = Camera()
        elif key == shortcuts.KEY_LAYERS:
            self.focused = False
            self.action(LAYERS, 0)
        elif key == shortcuts.KEY_FOCUS:
            self.action(FOCUS, 0)
        elif key == shortcuts.KEY_EXPORT and not self.export_job.active():
            self.action(EXPORT, 0)

    def trim(mut self):
        # A scan borrows visibility ordinals. Leave it intact until it finishes
        # or is cancelled. Stroke samples, layer state and undo never go away.
        self.release_requested = Bool(self.eraser.pending) or Bool(self.selection.pending) or Bool(self.matching)
        if not self.release_requested:
            self.studio.release_visibility()

    def input(mut self, kind: Int32, id: Int32, x: Float32, y: Float32):
        if kind == h.MEMORY_PRESSURE:
            self.trim()
            return
        if self.journal.status == log.WAITING:
            return
        if self.transform_draft:
            if kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE:
                self.cancel()
            elif kind == h.ACTION or kind == h.SEMANTIC_ACTION:
                if id == tp.CANCEL:
                    self.cancel()
                elif self.repeating:
                    return
                elif id == tp.COPY:
                    self.apply_transform()
                else:
                    self.transform_draft.value().action(id, x)
            return
        if self.matching:
            if (((kind == h.ACTION or kind == h.SEMANTIC_ACTION) and id == SAME_RGB)
                    or (kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE)):
                self.cancel()
            return
        if self.tracing:
            if (((kind == h.ACTION or kind == h.SEMANTIC_ACTION) and id == PEN_COPY)
                    or (kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE)):
                self.cancel()
            return
        if self.eraser.finishing:
            if (((kind == h.ACTION or kind == h.SEMANTIC_ACTION) and id == ERASE)
                    or (kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE)):
                self.cancel()
            return
        var touch = Contact(Int(id), x, y)
        if self.camera.tracking and self.camera.first.id == Int(id):
            if kind == h.TOUCH_UPDATE:
                _ = self.history_tap.update(touch, perf_counter_ns())
                self.camera.first = touch
            elif kind == h.TOUCH_END or kind == h.POINTER_CANCEL:
                self.camera.tracking = False
        if kind == h.SHORTCUT:
            self.shortcut(id)
        elif kind == h.ACTION or kind == h.SEMANTIC_ACTION:
            self.action(id, x)
        elif self.camera.navigating:
            if kind == h.TOUCH_BEGIN:
                self.history_tap.join(touch, perf_counter_ns())
            elif kind == h.TOUCH_UPDATE:
                _ = self.history_tap.update(touch, perf_counter_ns())
                if not self.history_tap.possible:
                    self.camera.move(touch)
            elif kind == h.TOUCH_END or kind == h.POINTER_CANCEL:
                var taps = self.history_tap.update(touch, perf_counter_ns(), True, kind == h.POINTER_CANCEL)
                if not self.history_tap.possible:
                    self.camera.end(Int(id))
                    if not self.history_tap.held:
                        self.camera.navigating = False
                    if taps == UNDO_FINGERS or taps == REDO_FINGERS:
                        self.camera.navigating = False
                        self.action(Int32(UNDO if taps == UNDO_FINGERS else REDO), 0)
        elif kind == h.TOUCH_BEGIN or kind == h.POINTER_DOWN:
            if self.file_menu:
                if not self.below_panel(y):
                    self.file_menu = False
                return
            if not self.paper_top <= y < self.paper_bottom or self.below_panel(y):
                return
            if kind == h.TOUCH_BEGIN:
                if self.busy() and self.stylus:
                    return
                # Navigation is available on locked layers and in the margins.
                if self.camera.tracking and self.camera.first.id != Int(id):
                    self.cancel()
                    self.history_tap.join(touch, perf_counter_ns())
                    self.camera.begin(touch)
                    return
                self.history_tap.start(touch, perf_counter_ns())
                self.camera.tracking = True
                self.camera.first = Contact(Int(id), x, y)
            if self.page.contains(x, y) and self.begin(self.page.sample(1, x, y)):
                self.camera.first = Contact(Int(id), x, y)
                self.stylus = False
                self.pointer = Int(id)
                self.status = "Moxi Ink"
        elif self.busy() and not self.stylus and self.pointer == Int(id):
            self.camera.first = Contact(Int(id), x, y)
            if kind == h.POINTER_CANCEL:
                self.cancel()
            elif kind == h.TOUCH_UPDATE or kind == h.POINTER_MOVE or kind == h.TOUCH_END or kind == h.POINTER_UP:
                if self.shape.active:
                    self.shape_to(self.page.sample(1,x,y), kind == h.TOUCH_END or kind == h.POINTER_UP)
                    return
                if self.pen.active:
                    self.pen_to(self.page.sample(1,x,y), kind == h.TOUCH_END or kind == h.POINTER_UP)
                    return
                if self.selection.active:
                    self.select_to(self.page.sample(1, x, y), kind == h.TOUCH_END or kind == h.POINTER_UP)
                    return
                if self.nodes.active:
                    self.move_node(self.page.sample(1, x, y), kind == h.TOUCH_END or kind == h.POINTER_UP)
                    return
                if self.eraser.active:
                    self.sweep(self.page.sample(1, x, y), kind == h.TOUCH_END or kind == h.POINTER_UP)
                    return
                var n = len(self.studio.live.samples)
                var point = self.page.sample(n+1, x, y)
                var last = self.studio.live.samples[n-1]
                if (point.x != last.x or point.y != last.y) and not self.stroke_full():
                    if not self.studio.live.append(point):
                        self.cancel_live()
                        return
                if kind == h.TOUCH_END or kind == h.POINTER_UP:
                    self.commit()

    def append_ink(mut self, sample: InkSample, event: h.InkInput, predicted: Bool = False) -> Bool:
        if self.preset == TILT_PRESET:
            if predicted:
                return self.tilt.append_prediction(self.studio.live, sample, Float64(event.altitude),
                                                   Float64(event.azimuth), event.flags)
            return self.tilt.append(self.studio.live, sample, Float64(event.altitude), Float64(event.azimuth), event.flags)
        if predicted:
            return self.studio.live.append_prediction(sample)
        return self.studio.live.append(sample)

    def ink_input(mut self, event: h.InkInput):
        if self.transform_draft or self.tracing or self.matching or self.eraser.finishing or self.journal.status == log.WAITING:
            return
        if event.phase == h.INK_BEGIN:
            if self.file_menu:
                if not self.below_panel(event.y):
                    self.file_menu = False
                return
            if (not self.paper_top <= event.y < self.paper_bottom or not self.page.contains(event.x, event.y)
                    or self.below_panel(event.y)):
                return
            self.camera.navigating = False
            self.camera.tracking = False
            if self.busy() and not self.stylus:
                self.cancel()
            if self.begin(self.page.sample(Int(event.sample_id), event.x, event.y, event.pressure, event.timestamp),
                          (event.flags & h.INK_INVERTED) != 0):
                if self.preset == TILT_PRESET and self.studio.active:
                    _ = self.tilt.attach_start(self.studio.live, Float64(event.altitude), Float64(event.azimuth), event.flags)
                self.stylus = True
                self.pointer = Int(event.pointer_id)
                self.status = "Moxi Ink"
            return
        if not self.busy() or not self.stylus or self.pointer != Int(event.pointer_id):
            return
        if event.phase == h.INK_CANCEL:
            self.cancel()
            return
        if self.shape.active:
            if (event.flags & h.INK_PREDICTED) == 0 and (event.phase == h.INK_UPDATE or event.phase == h.INK_END):
                self.shape_to(self.page.sample(Int(event.sample_id),event.x,event.y),event.phase == h.INK_END)
            return
        if self.pen.active:
            if (event.flags & h.INK_PREDICTED) == 0 and (event.phase == h.INK_UPDATE or event.phase == h.INK_END):
                self.pen_to(self.page.sample(Int(event.sample_id),event.x,event.y),event.phase == h.INK_END)
            return
        if self.selection.active:
            if (event.flags & h.INK_PREDICTED) == 0 and (event.phase == h.INK_UPDATE or event.phase == h.INK_END):
                self.select_to(self.page.sample(Int(event.sample_id), event.x, event.y), event.phase == h.INK_END)
            return
        if self.nodes.active:
            if (event.flags & h.INK_PREDICTED) == 0 and (event.phase == h.INK_UPDATE or event.phase == h.INK_END):
                self.move_node(self.page.sample(Int(event.sample_id), event.x, event.y), event.phase == h.INK_END)
            return
        if self.eraser.active:
            if (event.flags & h.INK_PREDICTED) == 0 and (event.phase == h.INK_UPDATE or event.phase == h.INK_END):
                self.sweep(self.page.sample(Int(event.sample_id), event.x, event.y), event.phase == h.INK_END)
            return
        if event.phase == h.INK_PREDICTIONS_CLEAR:
            self.studio.live.clear_predictions()
            return
        var sample = self.page.sample(Int(event.sample_id), event.x, event.y, event.pressure, event.timestamp)
        if (event.flags & h.INK_PREDICTED) != 0:
            if not self.stroke_full():
                _ = self.append_ink(sample, event, True)
            return
        if event.phase == h.INK_END:
            var n = len(self.studio.live.samples)
            if self.studio.live.samples[n-1].id != sample.id and not self.stroke_full():
                if not self.append_ink(sample, event):
                    self.cancel_live()
                    return
            self.commit()
        elif event.phase == h.INK_UPDATE or event.phase == h.INK_ESTIMATE_UPDATE:
            if self.stroke_full() and sample.id > self.studio.live.samples[len(self.studio.live.samples)-1].id:
                return
            if not self.append_ink(sample, event) and event.phase == h.INK_UPDATE:
                self.cancel_live()
