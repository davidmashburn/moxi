"""Visit visible anchors and centers in bounded steps. Only act on a complete result."""
from std.math import isfinite, sqrt
from .studio import Studio
from .visibility import BOUNDS_PAGE, InkBounds, VISIBILITY_BLOCK

comptime SNAP_MAX_LAYERS = 64
comptime SNAP_MAX_BURST = 65536
comptime SNAP_MIN_ZOOM = 1e-6
comptime SNAP_MAX_ZOOM = 1e6
comptime SNAP_MAX_TOLERANCE_PX = 4096


@fieldwise_init
struct SnapTargets(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime ANCHORS = Self(1)
    comptime CENTERS = Self(2)
    comptime BOTH = Self(3)


@fieldwise_init
struct SnapKind(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime NONE = Self(0)
    comptime ANCHOR = Self(1)
    comptime CENTER = Self(2)


@fieldwise_init
struct SnapState(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime RUNNING = Self(0)
    comptime COMPLETE = Self(1)
    comptime STALE = Self(2)


@fieldwise_init
struct SnapResult(ImplicitlyCopyable):
    var found: Bool
    var complete: Bool
    var stale: Bool
    var slot: Int
    var node: Int
    var kind: SnapKind
    var layer: Int
    var paint_position: Int
    var x: Float64
    var y: Float64
    var distance_squared: Float64


@fieldwise_init
struct _Phase(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime LAYER = Self(0)
    comptime ROW = Self(1)
    comptime ANCHORS = Self(2)
    comptime BOUNDS = Self(3)
    comptime CENTER = Self(4)


struct SnapCursor(Movable):
    var state: SnapState
    var work_last: Int
    var work_total: Int
    var pages_tested: Int
    var blocks_tested: Int
    var bounds_tested: Int
    var fallback_rows: Int
    var anchors_tested: Int
    var bounds_points_tested: Int
    var marks_tested: Int
    var rows_done: Int
    var _revision: UInt64
    var _current_layer: Int
    var _marks_count: Int
    var _marks_owner: Int
    var _layers_count: Int
    var _generations: SIMD[DType.uint64,64]
    var _styles: SIMD[DType.int64,64]
    var _sizes: SIMD[DType.int64,64]
    var _query_x: Float64
    var _query_y: Float64
    var _radius_squared: Float64
    var _view: InkBounds
    var _layer: Int
    var _only_layer: Bool
    var _locked: Bool
    var _anchors: Bool
    var _centers: Bool
    var _exclude_slot: Int
    var _exclude_node: Int
    var _indexed: Bool
    var _phase: _Phase
    var _position: Int
    var _cached: Int
    var _prefix_missed: Bool
    var _page_checked: Int
    var _block_checked: Int
    var _slot: Int
    var _paint_position: Int
    var _curve: Int
    var _node: Int
    var _node_count: Int
    var _render: Int
    var _dx: Float64
    var _dy: Float64
    var _center_ready: Bool
    var _center_x: Float64
    var _center_y: Float64
    var _bounds: InkBounds
    var _bad_bounds: Bool
    var _best: SnapResult

    def __init__(out self, studio: Studio, x: Float64, y: Float64,
                 zoom: Float64, tolerance_px: Float64 = 10, layer: Int = -1,
                 include_locked: Bool = False, targets: SnapTargets = SnapTargets.BOTH,
                 exclude_slot: Int = -1, exclude_node: Int = -1,
                 indexed: Bool = True) raises:
        if (not isfinite(x) or not isfinite(y) or abs(x)>2e12 or abs(y)>2e12
                or not isfinite(zoom) or zoom<SNAP_MIN_ZOOM or zoom>SNAP_MAX_ZOOM
                or not isfinite(tolerance_px) or tolerance_px<0 or tolerance_px>SNAP_MAX_TOLERANCE_PX
                or not 0<len(studio.layers)<=SNAP_MAX_LAYERS
                or layer < -1 or layer>=len(studio.layers)
                or not 1<=targets.value<=3 or exclude_slot < -1 or exclude_node < -1):
            raise Error("Invalid snap query")
        self.state = SnapState.RUNNING
        self.work_last = 0
        self.work_total = 0
        self.pages_tested = 0
        self.blocks_tested = 0
        self.bounds_tested = 0
        self.fallback_rows = 0
        self.anchors_tested = 0
        self.bounds_points_tested = 0
        self.marks_tested = 0
        self.rows_done = 0
        self._revision = studio.revision
        self._current_layer = studio.current_layer
        self._marks_count = len(studio.marks)
        self._marks_owner = studio.marks.storage_identity()
        self._layers_count = len(studio.layers)
        self._generations = 0
        self._styles = 0
        self._sizes = 0
        for i in range(len(studio.layers)):
            self._generations[i] = studio.layers[i].visibility.generation()
            self._styles[i] = Int64(Self._style(studio,i))
            self._sizes[i] = Int64(len(studio.layers[i].slots))
        self._query_x = x
        self._query_y = y
        var radius = tolerance_px/zoom
        self._radius_squared = radius*radius
        self._view = Self._search_box(x,y,radius)
        self._layer = studio.order.at(len(studio.layers)-1) if layer<0 else layer
        self._only_layer = layer>=0
        self._locked = include_locked
        self._anchors = (targets.value&1) != 0
        self._centers = (targets.value&2) != 0
        self._exclude_slot = exclude_slot
        self._exclude_node = exclude_node
        self._indexed = indexed
        self._phase = _Phase.LAYER
        self._position = -1
        self._cached = 0
        self._prefix_missed = False
        self._page_checked = -1
        self._block_checked = -1
        self._slot = -1
        self._paint_position = -1
        self._curve = -1
        self._node = 0
        self._node_count = 0
        self._render = 0
        self._dx = 0
        self._dy = 0
        self._center_ready = False
        self._center_x = 0
        self._center_y = 0
        self._bounds = InkBounds.empty()
        self._bad_bounds = False
        self._best = SnapResult(False,False,False,-1,-1,SnapKind.NONE,-1,-1,x,y,self._radius_squared)

    @staticmethod
    def _search_box(x: Float64, y: Float64, radius: Float64) -> InkBounds:
        # The final distance uses rounded subtraction and squaring. A tight
        # box can discard an eligible filled vertex near cancellation or when
        # tiny squared distances underflow. Only pad the broad phase.
        var guard = 8e-15*max(1.0,max(radius,max(abs(x),abs(y))))
        return InkBounds(x-radius-guard,y-radius-guard,x+radius+guard,y+radius+guard)

    @staticmethod
    def _style(studio: Studio, layer: Int) -> Int:
        var style = studio.layers[layer].style
        return Int(style.visible)+2*Int(style.locked)+4*style.opacity

    def is_current(self, studio: Studio) -> Bool:
        """At most 64 layer checks. Direct unannounced geometry writes are forbidden."""
        if (studio.revision != self._revision or studio.current_layer != self._current_layer
                or len(studio.marks) != self._marks_count or len(studio.layers) != self._layers_count
                or studio.marks.storage_identity() != self._marks_owner):
            return False
        for i in range(self._layers_count):
            if (studio.layers[i].visibility.generation() != self._generations[i]
                    or Self._style(studio,i) != Int(self._styles[i])
                    or len(studio.layers[i].slots) != Int(self._sizes[i])):
                return False
        return True

    def cancel(mut self):
        self.state = SnapState.STALE

    def result(self) -> SnapResult:
        var result = self._best
        result.complete = self.state == SnapState.COMPLETE
        result.stale = self.state == SnapState.STALE
        return result

    def _previous_layer(mut self, studio: Studio):
        var lower = studio.order.position(self._layer)-1
        self._layer = -1 if self._only_layer or lower < 0 else studio.order.at(lower)
        self._phase = _Phase.LAYER

    def _consider(mut self, x: Float64, y: Float64, node: Int, kind: SnapKind):
        if not isfinite(x) or not isfinite(y):
            return
        var dx = x-self._query_x
        var dy = y-self._query_y
        var distance = dx*dx+dy*dy
        if distance>self._radius_squared:
            return
        # Traversal already visits ties in priority order, including the
        # first anchor over the center of the same mark.
        if not self._best.found or distance<self._best.distance_squared:
            self._best = SnapResult(True,False,False,self._slot,node,kind,self._layer,
                                    self._paint_position,x,y,distance)
            # No later tie can win even when a tiny offset squares to zero.
            if distance == 0:
                self.state = SnapState.COMPLETE
            elif self._indexed and distance < self._radius_squared*.25:
                # Halve the search radius or better before paying for a new
                # box. The best result still ranks every surviving candidate.
                self._radius_squared = distance
                self._view = Self._search_box(self._query_x,self._query_y,sqrt(distance))

    def _extend_bounds(mut self, x: Float64, y: Float64, width: Float64, filled: Bool):
        if (not isfinite(x) or not isfinite(y) or abs(x)>1e12 or abs(y)>1e12
                or (not filled and (not isfinite(width) or width<0 or width>1e6))):
            self._bad_bounds = True
            return
        var radius: Float64 = 0
        var guard: Float64 = 0
        if not filled:
            radius = width/2
            guard = 8e-15*max(1.0,max(radius,max(abs(x),abs(y))))
        self._bounds = self._bounds.union(InkBounds(x-radius-guard,y-radius-guard,
                                                    x+radius+guard,y+radius+guard))

    def advance(mut self, studio: Studio, max_work: Int = 512) -> Bool:
        """True on COMPLETE or STALE. A partial miss is never a genuine empty.

        Work unit: one layer/page/block/row/anchor/bounds-point/center transition.
        Plus a fixed <=64-layer source check. No unbounded nested scan occurs.
        max_work clamps to [0,65536]; work_last reports actual units consumed.
        """
        self.work_last = 0
        if not self.is_current(studio):
            self.state = SnapState.STALE
        var budget = max(0,min(SNAP_MAX_BURST,max_work))
        while self.state == SnapState.RUNNING and self.work_last<budget:
            self.work_last += 1
            self.work_total += 1
            if self._phase == _Phase.LAYER:
                if self._layer<0:
                    self.state = SnapState.COMPLETE
                    continue
                ref layer = studio.layers[self._layer]
                if (not layer.style.visible or layer.style.opacity<=0
                        or (layer.style.locked and not self._locked)):
                    self._previous_layer(studio)
                    continue
                self._position = len(layer.slots)-1
                self._cached = min(layer.visibility.count(),len(layer.slots)) if self._indexed else 0
                self._prefix_missed = self._indexed and not layer.visibility.prefix_overlaps(self._view)
                self._page_checked = -1
                self._block_checked = -1
                self._phase = _Phase.ROW
            elif self._phase == _Phase.ROW:
                if self._position<0:
                    self._previous_layer(studio)
                    continue
                ref layer = studio.layers[self._layer]
                ref index = layer.visibility
                if self._position<self._cached and self._prefix_missed:
                    self.rows_done += self._position+1
                    self._position = -1
                    continue
                if (self._position<self._cached and index.use_blocks
                        and self._block_checked != self._position//VISIBILITY_BLOCK):
                    # Each summary costs one transition, including when
                    # the burst ends between a page hit and its first block.
                    if (self._position%BOUNDS_PAGE == BOUNDS_PAGE-1
                            and self._page_checked != self._position//BOUNDS_PAGE):
                        self._page_checked = self._position//BOUNDS_PAGE
                        self.pages_tested += 1
                        if not index.page_overlaps(self._page_checked,self._view):
                            self._position -= BOUNDS_PAGE
                            self.rows_done += BOUNDS_PAGE
                        continue
                    self._block_checked = self._position//VISIBILITY_BLOCK
                    self.blocks_tested += 1
                    if not index.block_overlaps(self._block_checked, self._view):
                        var skip = self._position%VISIBILITY_BLOCK+1
                        self._position -= skip
                        self.rows_done += skip
                    continue
                var position = self._position
                self._position -= 1
                self.rows_done += 1
                var box = InkBounds.empty()
                if position<self._cached:
                    self.bounds_tested += 1
                    box = index.cached_bounds(position)
                    if not box.overlaps(self._view):
                        continue
                else:
                    self.fallback_rows += 1
                var slot = layer.slots[position]
                if not 0<=slot<len(studio.marks):
                    self.state = SnapState.STALE
                    continue
                ref mark = studio.marks[slot]
                if (mark.hidden or mark.layer != self._layer or (mark.color&255) == 0
                        or (slot == self._exclude_slot and self._exclude_node<0)):
                    continue
                self.marks_tested += 1
                self._slot = slot
                self._paint_position = position
                self._curve = Int(mark.curve)
                if self._curve>=len(studio.curves) or self._curve>=len(studio.curve_info):
                    self.state = SnapState.STALE
                    continue
                self._node_count = studio.curves[self._curve].count() if self._curve>=0 else len(mark.points)
                # When all anchors fit, use the mark already in hand. Charge
                # each anchor and both phase transitions exactly as below.
                # Longer paths, curves and missing bounds remain resumable.
                if (self._curve < 0 and self._anchors and self._node_count+2 <= budget-self.work_last
                        and box.valid()):
                    var offset = studio.offset(slot)
                    for k in range(self._node_count):
                        self.anchors_tested += 1
                        self.work_last += 1
                        self.work_total += 1
                        if slot != self._exclude_slot or k != self._exclude_node:
                            var pt = mark.points[k]
                            self._consider(pt.x+offset.x,pt.y+offset.y,k,SnapKind.ANCHOR)
                            if self.state == SnapState.COMPLETE:
                                break
                    if self.state == SnapState.RUNNING:
                        self.work_last += 2
                        self.work_total += 2
                        if self._centers:
                            self._consider((box.x0+box.x1)/2,(box.y0+box.y1)/2,-1,SnapKind.CENTER)
                    continue
                self._node = 0
                self._render = 0
                var delta = studio.offset(slot)
                self._dx = delta.x
                self._dy = delta.y
                self._center_ready = box.valid()
                if self._center_ready:
                    self._center_x = (box.x0+box.x1)/2
                    self._center_y = (box.y0+box.y1)/2
                self._bounds = InkBounds.empty()
                self._bad_bounds = False
                if self._anchors or (self._centers and not self._center_ready and self._curve<0):
                    self._phase = _Phase.ANCHORS
                else:
                    self._phase = _Phase.BOUNDS
            elif self._phase == _Phase.ANCHORS:
                if self._node>=self._node_count:
                    self._phase = _Phase.BOUNDS if self._curve>=0 else _Phase.CENTER
                    continue
                var node = self._node
                self._node += 1
                var x: Float64
                var y: Float64
                if self._curve>=0:
                    var knot = studio.curves[self._curve]._knots[node]
                    x = knot.x
                    y = knot.y
                else:
                    var point = studio.marks[self._slot].points[node]
                    x = point.x
                    y = point.y
                    if self._centers and not self._center_ready:
                        self.bounds_points_tested += 1
                        self._extend_bounds(x,y,point.width,studio.marks[self._slot].filled)
                if self._anchors:
                    self.anchors_tested += 1
                    if self._slot != self._exclude_slot or node != self._exclude_node:
                        self._consider(x+self._dx,y+self._dy,node,SnapKind.ANCHOR)
            elif self._phase == _Phase.BOUNDS:
                if self._centers and not self._center_ready:
                    if self._curve>=0:
                        # Curves retain exact author bounds in CurveInfo; their
                        # mark.points is deliberately empty. This call is O(1).
                        var box = studio.bounds(self._slot)
                        if box.valid():
                            self._center_x = (box.x0+box.x1)/2
                            self._center_y = (box.y0+box.y1)/2
                            self._center_ready = True
                        self._phase = _Phase.CENTER
                        continue
                    ref mark = studio.marks[self._slot]
                    if self._render<len(mark.points):
                        var point = mark.points[self._render]
                        self._render += 1
                        self.bounds_points_tested += 1
                        self._extend_bounds(point.x,point.y,point.width,mark.filled)
                        continue
                self._phase = _Phase.CENTER
            else:
                if self._centers:
                    if not self._center_ready and not self._bad_bounds and self._bounds.valid():
                        var box = self._bounds
                        # Match Studio.bounds() operation order before midpoint.
                        var x0 = box.x0+self._dx
                        var x1 = box.x1+self._dx
                        var y0 = box.y0+self._dy
                        var y1 = box.y1+self._dy
                        self._center_x = (x0+x1)/2
                        self._center_y = (y0+y1)/2
                        self._center_ready = True
                    if self._center_ready:
                        self._consider(self._center_x,self._center_y,-1,SnapKind.CENTER)
                self._phase = _Phase.ROW
        return self.state != SnapState.RUNNING
