"""Erase whole marks or stage pressure cuts until the complete sweep is available."""
from std.time import perf_counter_ns
from moxi_vector.erase_scan import ProgressiveEraser
from moxi_vector.ink import InkSample, InkVertex
from moxi_vector.trim import Gap
from moxi_vector.pick import InkSweep, mark_hit, sweep_bounds
from moxi_vector.studio import Studio



struct Eraser(Movable):
    var selected: Bool
    var cutting: Bool
    var diameter: Float32
    var gaps: List[Gap]
    var trail: List[InkVertex]
    var active: Bool
    var hits: List[Int]
    var point: InkSample
    var radius: Float64
    var pending: Optional[ProgressiveEraser]
    var finishing: Bool
    var failed: Bool

    def __init__(out self) raises:
        self.cutting = False
        self.diameter = 12
        self.gaps = List[Gap]()
        self.trail = List[InkVertex]()
        self.selected = False
        self.active = False
        self.hits = List[Int]()
        self.point = InkSample(0, 0, 0)
        self.radius = 0
        self.pending = None
        self.finishing = False
        self.failed = False

    def begin(mut self, mut studio: Studio, point: InkSample, radius: Float64) -> Bool:
        if self.active or studio.active or not point.valid():
            return False
        self.point = point
        self.radius = radius
        self.failed = False
        self.active = True
        if self.cutting:
            self.trail.append(InkVertex(point.x,point.y,2*radius))
        if self.cutting or len(studio.layers[studio.current_layer].slots) >= 8192 or studio.curve_samples_used > 8192:
            try:
                self.pending = Optional(ProgressiveEraser(studio, point.x, point.y, radius, cutting=self.cutting))
            except:
                self.fail(studio)
            return False
        return self.sweep(studio, point)

    def sweep(mut self, mut studio: Studio, point: InkSample) -> Bool:
        if not self.active or not point.valid():
            return False
        if self.pending:
            try:
                if self.pending.value().enqueue(point.x, point.y):
                    if self.cutting and (point.x != self.point.x or point.y != self.point.y):
                        if len(self.trail) >= 2048:
                            self.fail(studio)
                            return False
                        self.trail.append(InkVertex(point.x,point.y,2*self.radius))
                    self.point = point
                    return False
            except:
                self.fail(studio)
                return False
            self.fail(studio)
            return False
        var before = len(self.hits)
        var sweep = InkSweep(self.point.x, self.point.y, point.x, point.y, self.radius)
        var view = sweep_bounds(sweep)
        var layer = studio.current_layer
        var pos = len(studio.layers[layer].slots)
        while pos > 0:
            pos = studio.layers[layer].visibility.previous_candidate(pos, view)
            if pos < 0:
                break
            var slot = studio.layers[layer].slots[pos]
            if studio.can_touch(slot) and mark_hit(studio, slot, sweep):
                self.hits.append(slot)
                studio.marks[slot].hidden = True
        self.point = point
        return len(self.hits) > before

    def seal(mut self, mut studio: Studio):
        try:
            self.pending.value().seal()
            self.finishing = True
        except:
            self.fail(studio)

    def advance(mut self, mut studio: Studio) -> Bool:
        if not self.pending:
            return False
        var started = perf_counter_ns()
        try:
            # Poll the deadline between chunks. Each can visit up to 128
            # candidates or 8192 samples plus the last indivisible mark.
            for _ in range(16384):
                if self.pending.value().advance(studio, 128, 512 if self.cutting else 8192):
                    if self.cutting:
                        self.gaps = self.pending.value().take_gaps(studio)
                        self.pending = None
                        return True
                    self.hits = self.pending.value().take_result(studio)
                    self.pending = None
                    for slot in self.hits:
                        studio.marks[slot].hidden = True
                    return True
                if not self.pending.value().queued or perf_counter_ns()-started >= 4_000_000:
                    break
        except:
            self.fail(studio)
        return False

    def fail(mut self, mut studio: Studio):
        self.cancel(studio)
        self.failed = True

    def cancel(mut self, mut studio: Studio):
        self.trail.clear()
        self.gaps.clear()
        for slot in self.hits:
            studio.marks[slot].hidden = False
        self.hits = List[Int]()
        self.pending = None
        self.finishing = False
        self.active = False

    def finish(mut self, mut studio: Studio):
        studio.finish_erase(self.hits)
        self.hits = List[Int]()
        self.pending = None
        self.finishing = False
        self.active = False
