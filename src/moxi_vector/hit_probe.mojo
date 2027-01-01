"""Reverse paint-order scan for color sampling and selecting behind a hit."""
from .bezier import bezier_hit, BezierHitState
from .studio import Studio
from .visibility import BOUNDS_PAGE, VISIBILITY_BLOCK, paint_position
from .pick import InkSweep, checked_mark_paint, sweep_bounds


# A million positions in disjoint blocks can fit in one update without
# raising the limits on individual bounds, exact marks or curve samples.
comptime _POSITIONS_PER_FRAME = 8192
comptime _SAMPLES_PER_FRAME = 32768
comptime _EMPTY_BLOCKS_PER_FRAME = 32768


struct HitProbe(ImplicitlyCopyable):
    var revision: UInt64
    var mark_count: Int
    var owner: Int
    var layer: Int
    var before: Int
    var sweep: InkSweep
    var slot: Int
    var color: UInt32
    var done: Bool

    var checked_layer: Int
    var start: Int
    var floor: Int

    def __init__(out self, book: Studio, x: Float64, y: Float64,
                 below: Int = -1, radius: Float64 = 0) raises:
        self.sweep = InkSweep(x,y,x,y,radius)
        if book.active or not self.sweep.valid():
            raise Error("Need a stable drawing and a valid tap")
        self.revision = book.revision
        self.mark_count = len(book.marks)
        self.owner = book.marks.storage_identity()
        self.layer = book.order.at(len(book.layers)-1) if len(book.layers) else -1
        self.before = len(book.layers[self.layer].slots) if self.layer >= 0 else 0
        self.checked_layer = -1
        self.start = -1
        self.floor = 0
        if below >= 0:
            if not book.can_touch(below):
                raise Error("Need an editable object")
            self.layer = book.current_layer
            self.start = paint_position(book.layers[self.layer].slots,below)
            if self.start < 0:
                raise Error("Missing selected object")
            self.before = self.start
        self.slot = -1
        self.color = 0
        self.done = False

    def advance(mut self, book: Studio, positions: Int = _POSITIONS_PER_FRAME,
                samples: Int = _SAMPLES_PER_FRAME) raises -> Bool:
        """Bound visited positions and exact tests. One mark is atomic.

        Document edits invalidate the cursor. Cache eviction is fine because
        the cursor stores only a layer and display ordinal. All bounds are
        read again on each visit. Discard before entering a gesture preview.
        """
        return self._advance(book,positions,samples,0)

    def advance_frame(mut self, book: Studio) raises -> Bool:
        """Share an extra allowance for cheap block rejections across layers."""
        return self._advance(book,_POSITIONS_PER_FRAME,_SAMPLES_PER_FRAME,_EMPTY_BLOCKS_PER_FRAME)

    def _advance(mut self, book: Studio, positions: Int, samples: Int, var blocks: Int) raises -> Bool:
        if (book.active or book.revision != self.revision or self.owner != book.marks.storage_identity()
                or len(book.marks) != self.mark_count
                or positions <= 0 or samples <= 0):
            raise Error("Invalid hit query")
        var work = 0
        var points = 0
        var view = sweep_bounds(self.sweep)
        while not self.done and work < positions and points < samples:
            if self.layer < 0:
                self.done = True
                break
            ref layer = book.layers[self.layer]
            ref index = layer.visibility
            # Sampling sees through holes. Cycling selects author geometry.
            if self.start < 0 and self.layer != self.checked_layer:
                self.checked_layer = self.layer
                if layer.boundary.count() and layer.style.visible and layer.style.opacity:
                    points += layer.boundary.count()
                    if bezier_hit(layer.boundary,self.sweep.x0,self.sweep.y0,0,True) != BezierHitState.HIT:
                        self.before = 0
            if (self.before <= self.floor or not layer.style.visible or layer.style.opacity == 0
                    or (self.before <= index.count() and not index.prefix_overlaps(view))):
                if self.start >= 0:
                    # Search [0,start) then (start,end), excluding the current
                    # object. Reuse the same budget across the wrap.
                    if self.floor:
                        self.done = True
                        break
                    self.floor = self.start+1
                    self.before = len(layer.slots)
                    work += 1
                    continue
                var lower = book.order.position(self.layer)-1
                self.layer = book.order.at(lower) if lower >= 0 else -1
                if self.layer >= 0:
                    self.before = len(book.layers[self.layer].slots)
                work += 1
                continue
            var pos = self.before-1
            if pos < index.count() and index.use_blocks and not index.block_overlaps(pos//VISIBILITY_BLOCK,view):
                if blocks:
                    # Skip to the lower edge of each rejected block. The
                    # first may be partial and a Behind wrap sets a floor
                    # inside the last one. Never cross either boundary.
                    self.before = max(self.floor,pos-pos%VISIBILITY_BLOCK)
                    blocks -= 1
                    while blocks and self.before > self.floor:
                        # A rejected page costs exactly as much allowance
                        # as its constituent blocks. Leave partial pages to
                        # the normal loop at either end of the search.
                        comptime PAGE_BLOCKS = BOUNDS_PAGE//VISIBILITY_BLOCK
                        if (self.before%BOUNDS_PAGE == 0 and blocks >= PAGE_BLOCKS
                                and self.before-self.floor >= BOUNDS_PAGE
                                and not index.page_overlaps(self.before//BOUNDS_PAGE-1,view)):
                            self.before -= BOUNDS_PAGE
                            blocks -= PAGE_BLOCKS
                            continue
                        var block = (self.before-1)//VISIBILITY_BLOCK
                        if index.block_overlaps(block,view):
                            break
                        self.before = max(self.floor,block*VISIBILITY_BLOCK)
                        blocks -= 1
                    continue
                # The position-limited path may stop inside a rejected
                # page. Charge only the positions actually skipped.
                var span = pos%VISIBILITY_BLOCK+1
                if self.before%BOUNDS_PAGE == 0 and not index.page_overlaps(pos//BOUNDS_PAGE,view):
                    span = BOUNDS_PAGE
                var skip = min(min(positions-work,self.before-self.floor),span)
                self.before -= skip
                work += skip
                continue
            self.before = pos
            work += 1
            if pos < index.count() and not index.cached_bounds(pos).overlaps(view):
                continue
            var candidate = layer.slots[pos]
            ref mark = book.marks[candidate]
            if (mark.hidden or (self.start < 0 and (mark.color & 255) == 0
                    and (mark.curve < 0 or not book.curve_info[Int(mark.curve)].outline))):
                continue
            if mark.curve >= 0:
                if pos >= index.count() and not book.bounds(candidate).overlaps(view):
                    continue
                points += book.curve_info[Int(mark.curve)].sample_count()
            else:
                points += len(mark.points)
            var paint = checked_mark_paint(book,candidate,self.sweep)
            if paint and (self.start >= 0 or (paint.value() & 255) != 0):
                self.color = paint.value()
                self.slot = candidate
                self.done = True
        return self.done
