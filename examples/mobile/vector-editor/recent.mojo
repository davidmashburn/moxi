"""Keep undo of small appended objects independent of the size of the painting."""
from moxi_vector.studio import APPEND_MARK, APPEND_GROUP, INSERT_GROUP, EDIT_CONTOUR, Studio, Mark
from moxi_vector.blob import blob_target
from moxi_vector.boolean import MAX_BOOLEAN_INPUT

# Below this size favor the ordinary cache and avoid redrawing the same
# strokes on every warm frame. Keep the boundary stable at the crossover.
comptime RECENT_MIN_BASE = 1024
comptime RECENT_MARKS = 8
comptime RECENT_PER_MARK = 16
comptime RECENT_POINTS = 64


@fieldwise_init
struct RecentInk(ImplicitlyCopyable):
    # Keep a few small appends outside the backing image. Within one
    # epoch the cached boundary only moves forward, even across undo/redo.
    var epoch: UInt64
    var layer: Int
    var cursor: Int
    var marks: Int

    def cost(self, studio: Studio, item: Mark) -> Int:
        if item.layer != self.layer or item.hidden or item.placement >= 0:
            return 0
        # Display emits native cubic commands. Hit-test tessellation can be
        # much larger, but isn't visited here. Undo keeps curve rows for redo.
        var n = studio.curves[Int(item.curve)].count() if item.curve >= 0 else len(item.points)
        return n if 0 < n <= RECENT_PER_MARK else 0

    def prepare(mut self, studio: Studio, epoch: UInt64, flush: Bool) -> Int:
        var same = self.layer == studio.current_layer and self.epoch == epoch
        var floor = self.cursor if same else 0
        self.layer = studio.current_layer
        self.epoch = epoch
        self.cursor = studio.cursor
        self.marks = len(studio.marks)
        var points = 0
        if not flush:
            # Groups are indivisible. The cursor counts commands while the
            # bitmap boundary counts objects, including every reflection.
            while self.cursor > floor:
                var n = append_count(studio.history[self.cursor-1])
                if (not n or self.marks-n < RECENT_MIN_BASE
                        or len(studio.marks)-self.marks+n > RECENT_MARKS):
                    break
                for i in range(self.marks-n,self.marks):
                    var cost = self.cost(studio,studio.marks[i])
                    if not cost or points+cost > RECENT_POINTS:
                        return len(studio.marks)-self.marks
                    points += cost
                self.cursor -= 1
                self.marks -= n
        return len(studio.marks)-self.marks

    def retains_blob(self, studio: Studio, epoch: UInt64, slot: Int, redo: Bool) -> Bool:
        """Only exchange the same fill that was painted above the image."""
        if (slot < 0 or self.epoch != epoch or self.layer != studio.current_layer
                or blob_target(studio) != slot):
            return False
        var step = 0 if redo else 1
        var command = studio.cursor-step
        if not 0 <= command < len(studio.history) or studio.history[command] != EDIT_CONTOUR:
            return False
        var row = studio.contour_cursor-step
        if not 0 <= row < len(studio.contours):
            return False
        ref edit = studio.contours[row]
        # A cut, join, conversion, or reorder can affect the cached prefix.
        # A sparse node edit holds a patch, not a complete alternative fill.
        return (edit.slot == slot and edit.hidden < 0 and not edit.appended and not edit.in_place
                and edit.ink_row < 0 and not len(edit.indices) and edit.filled and not edit.info.outline
                and edit.alternate.closed and edit.alternate.count()+2 <= MAX_BOOLEAN_INPUT)

    def retains(self, studio: Studio, epoch: UInt64, redo: Bool) -> Bool:
        if self.epoch != epoch or self.layer != studio.current_layer:
            return False
        # More than one input can arrive between paints. Validate the whole
        # uncached suffix, falling back on very long unpainted bursts.
        var commands = studio.cursor-self.cursor
        var count = len(studio.marks)-self.marks
        if not 0 <= commands <= count <= 2*RECENT_MARKS:
            return False
        var found = 0
        for i in range(self.cursor,studio.cursor):
            var n = append_count(studio.history[i])
            if not n:
                return False
            found += n
        if found != count:
            return False
        for i in range(self.marks,len(studio.marks)):
            if not self.cost(studio,studio.marks[i]):
                return False
        if not redo:
            return count > 0
        if not studio.can_redo():
            return False
        var n = append_count(studio.history[studio.cursor])
        if not 0 < n <= min(RECENT_MARKS,len(studio.undone)):
            return False
        for i in range(len(studio.undone)-n,len(studio.undone)):
            if not self.cost(studio,studio.undone[i]):
                return False
        return True


def append_count(entry: Int) -> Int:
    return 1 if entry == APPEND_MARK else APPEND_GROUP-entry if INSERT_GROUP <= entry < APPEND_GROUP else 0
