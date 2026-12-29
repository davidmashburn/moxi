"""Incremental erasing of committed marks on one layer.

Callers serialize gestures and discard the scan before replacing the document
or entering a node or move preview. No mark changes until the caller applies
the complete result. A single path is atomic, so budgets are soft limits.
"""
from std.collections import List
from .studio import Studio, MAX_DRAWING_MARKS
from .pick import InkSweep, checked_mark_hit, sweep_bounds
from .cut import contact, add_gap
from .trim import Gap
from .visibility import VISIBILITY_BLOCK

comptime ERASER_OPEN = 0
comptime ERASER_SEALED = 1
comptime ERASER_READY = 2
comptime ERASER_FAILED = 3
comptime ERASER_TAKEN = 4
comptime ERASER_CANCELLED = 5


struct ProgressiveEraser(Movable):
    var revision: UInt64
    var layer: Int
    var owner: Int
    var visibility_generation: UInt64
    var visibility_owner: Int
    var total: Int
    var position: Int
    var pending: List[InkSweep]
    var head: Int
    var queued: Int
    var queue_limit: Int
    var queue_peak: Int
    var last_x: Float64
    var last_y: Float64
    var radius: Float64
    var seen: List[UInt8]
    var result: List[Int]
    var max_results: Int
    var points: Int
    var tested: Int
    var segments: Int
    var state: Int
    var cutting: Bool
    var next_segment: Int
    var gaps: List[Gap]

    def __init__(out self, studio: Studio, x: Float64, y: Float64, radius: Float64,
                 max_results: Int = MAX_DRAWING_MARKS, max_segments: Int = 2048, cutting: Bool = False) raises:
        var first = InkSweep(x,y,x,y,radius)
        if studio.active or not first.valid() or not 1 <= max_results <= MAX_DRAWING_MARKS or not 1 <= max_segments <= 8192:
            raise Error("Invalid progressive eraser")
        self.layer = studio.current_layer
        ref layer = studio.layers[self.layer]
        self.revision = studio.revision
        self.owner = studio.marks.storage_identity()
        self.visibility_generation = layer.visibility.generation()
        self.visibility_owner = layer.visibility.storage_identity()
        self.total = len(layer.slots)
        self.position = self.total
        self.pending = List[InkSweep](capacity=max_segments)
        self.pending.append(first)
        self.head = 0
        self.queued = 1
        self.queue_limit = max_segments
        self.queue_peak = 1
        self.last_x = x
        self.last_y = y
        self.radius = radius
        self.seen = List[UInt8](capacity=(len(studio.marks)+7)//8)
        for _ in range((len(studio.marks)+7)//8):
            self.seen.append(0)
        self.result = List[Int]()
        self.max_results = max_results
        self.points = 0
        self.tested = 0
        self.segments = 0
        self.cutting = cutting
        self.next_segment = 0
        self.gaps = List[Gap]()
        self.state = ERASER_OPEN

    def retained_bytes(self) -> Int:
        return self.gaps.capacity()*24+self.pending.capacity()*40+self.seen.capacity()+self.result.capacity()*8

    def cancel(mut self):
        self.result.clear()
        self.queued = 0
        self.state = ERASER_CANCELLED

    def _validate(mut self, studio: Studio) raises:
        if self.state >= ERASER_FAILED:
            raise Error("Eraser failed, cancelled or consumed")
        if (studio.active or studio.revision != self.revision or studio.current_layer != self.layer
                or studio.marks.storage_identity() != self.owner
                or len(studio.layers[self.layer].slots) != self.total
                or studio.layers[self.layer].visibility.generation() != self.visibility_generation
                or studio.layers[self.layer].visibility.storage_identity() != self.visibility_owner):
            self.state = ERASER_FAILED
            raise Error("Drawing changed; cancel eraser")

    def enqueue(mut self, x: Float64, y: Float64) raises -> Bool:
        if self.state != ERASER_OPEN:
            raise Error("Eraser input already sealed")
        var sweep = InkSweep(self.last_x,self.last_y,x,y,self.radius)
        if not sweep.valid():
            self.state = ERASER_FAILED
            raise Error("Invalid eraser point")
        if x == self.last_x and y == self.last_y:
            return True
        if self.queued == self.queue_limit:
            return False  # Do not change last point. Caller must retry it.
        var at = (self.head+self.queued)%self.queue_limit
        if at == len(self.pending):
            self.pending.append(sweep)
        else:
            self.pending[at] = sweep
        self.queued += 1
        self.queue_peak = max(self.queue_peak,self.queued)
        self.last_x = x
        self.last_y = y
        return True

    def seal(mut self) raises:
        if self.state != ERASER_OPEN:
            raise Error("Eraser input already sealed")
        self.state = ERASER_SEALED

    def _advance(mut self, studio: Studio, max_candidates: Int, max_points: Int) raises -> Bool:
        self._validate(studio)
        if self.state == ERASER_READY:
            return True
        var work = 0
        var points = 0
        ref layer = studio.layers[self.layer]
        ref visibility = layer.visibility
        while self.queued > 0 and work < max_candidates and points < max_points:
            if self.position == 0:
                self.head = (self.head+1)%self.queue_limit
                self.queued -= 1
                self.segments += 1
                self.position = self.total
                work += 1
                continue
            var sweep = self.pending[self.head]
            var view = sweep_bounds(sweep)
            # The shortcut is valid only for a fully cached layer. An uncached
            # suffix must stay visible even when the cached prefix misses.
            if visibility.count() == self.total and view.valid() and not visibility.prefix_overlaps(view):
                self.position = 0
                work += 1
                continue
            var at = self.position-1
            # Bound visited ordinals even when all geometry is off-screen.
            if at < visibility.count() and view.valid():
                if visibility.use_blocks and (at%VISIBILITY_BLOCK == VISIBILITY_BLOCK-1 or at+1 == visibility.count()):
                    if not visibility.block_overlaps(at//VISIBILITY_BLOCK, view):
                        var skipped = min(at%VISIBILITY_BLOCK+1,max_candidates-work)
                        self.position -= skipped
                        work += skipped
                        continue
                if not visibility.cached_bounds(at).overlaps(view):
                    self.position -= 1
                    work += 1
                    continue
            self.position -= 1
            work += 1
            var slot = layer.slots[at]
            var bit = UInt8(1) << UInt8(slot%8)
            if self.seen[slot//8] & bit != 0 or not studio.can_touch(slot):
                continue
            self.tested += 1
            ref mark = studio.marks[slot]
            if self.cutting:
                if mark.filled or mark.curve >= 0 or not len(mark.points):
                    continue
                var delta = studio.offset(slot)
                var local = InkSweep(sweep.x0-delta.x,sweep.y0-delta.y,
                                     sweep.x1-delta.x,sweep.y1-delta.y,sweep.radius)
                var end = len(mark.points)-1
                var segments = max(1,end)
                var stop = min(segments,self.next_segment+max_points-points)
                for i in range(self.next_segment,stop):
                    var hit = contact(mark.points[i],mark.points[min(end,i+1)],local)
                    if hit.lo < hit.hi:
                        if end == 0:
                            add_gap(self.gaps,Gap(slot,0,0))
                        else:
                            var start = Float64(i)+hit.lo
                            var finish = Float64(i)+hit.hi
                            if start < finish:
                                add_gap(self.gaps,Gap(slot,start,finish))
                points += stop-self.next_segment
                if stop < segments:
                    self.position += 1
                    self.next_segment = stop
                else:
                    self.next_segment = 0
                continue
            if mark.curve >= 0:
                if at >= visibility.count() and view.valid() and not studio.bounds(slot).overlaps(view):
                    continue
                points += studio.curve_info[Int(mark.curve)].sample_count()
            else:
                points += len(mark.points)
            var hit = checked_mark_hit(studio, slot, sweep)
            if hit:
                if len(self.result) >= self.max_results:
                    raise Error("Progressive eraser result limit")
                if len(self.result) == self.result.capacity():
                    self.result.reserve(min(self.max_results,max(8,2*len(self.result))))
                self.result.append(slot)
                self.seen[slot//8] |= bit
        self.points += points
        if self.queued == 0 and self.state == ERASER_SEALED:
            self.state = ERASER_READY
        return self.state == ERASER_READY

    def advance(mut self, studio: Studio, max_candidates: Int = 128, max_points: Int = 8192) raises -> Bool:
        if max_candidates <= 0 or max_points <= 0:
            self._validate(studio)
            return self.state == ERASER_READY
        try:
            return self._advance(studio,max_candidates,max_points)
        except:
            self.state = ERASER_FAILED
            raise Error("Progressive eraser cancelled after query failure")

    def take_gaps(mut self, studio: Studio) raises -> List[Gap]:
        self._validate(studio)
        if self.state != ERASER_READY or not self.cutting:
            raise Error("Pressure eraser incomplete")
        self.state = ERASER_TAKEN
        var result = self.gaps^
        self.gaps = List[Gap]()
        return result^

    def take_result(mut self, studio: Studio) raises -> List[Int]:
        self._validate(studio)
        if self.state != ERASER_READY or self.cutting:
            raise Error("Progressive eraser incomplete")
        self.state = ERASER_TAKEN
        var result = self.result^
        self.result = List[Int]()
        return result^
