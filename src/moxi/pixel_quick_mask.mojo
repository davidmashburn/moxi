"""Paint page selection coverage independently of artwork and layer masks."""
from .pixel_channel import ChannelRef, PixelChannel, MAX_CHANNEL_TILES, SIDE
from .pixel_marquee import PixelMarquee
from .pixel_mask import LayerMask
from .pixel_mask_paint import MaskDelta, MaskPaint
from .pixel_morphology import SelectionFilter, SNAPSHOT
from .pixel_quick_overlay import QuickOverlay
from .pixel_tiles import PixelPlane


comptime CHANNEL_BYTES = MAX_CHANNEL_TILES*(SIDE*SIDE//8)
comptime MAX_STROKES = 64


struct QuickMask(Movable):
    """A temporary page-sized mask with a local, rolling stroke history.

    No selection starts with zero coverage. An edited empty selection stays
    explicit so subsequent paint cannot unexpectedly cover the whole image.
    Keep the original marquee outside this session for Cancel and unchanged
    Done. Use the scratch plane only with a mask brush between begin and end.
    """
    var overlay: QuickOverlay
    var plane: PixelPlane
    var _snapshot: Optional[SelectionFilter]
    var _paint: Optional[MaskPaint]
    var _history: List[MaskDelta]
    var _cursor: Int
    var _trimmed: Bool
    var _adding: Bool

    def __init__(out self, source: PixelMarquee, width: Int, height: Int) raises:
        self.overlay = QuickOverlay()
        self.plane = PixelPlane(width,height,2*CHANNEL_BYTES)
        self._snapshot = None
        self._paint = None
        self._history = List[MaskDelta]()
        self._cursor = 0
        self._trimmed = False
        self._adding = True
        if not source.active():
            self.plane.install_mask(LayerMask(ChannelRef(PixelChannel(width,height,False))))
        elif (source.channel.active() and source.count() == 1 and not source.feather
              and source.left == 0 and source.top == 0 and source.right == Float64(width)
              and source.bottom == Float64(height) and LayerMask(source.channel).fits(width,height)):
            var mask = LayerMask(source.channel)
            self.plane.install_mask(mask.inverted() if source.inverted else mask)
        else:
            self._snapshot = SelectionFilter(source,width,height,SNAPSHOT,0)

    def refresh(mut self, left: Int, top: Int, right: Int, bottom: Int) raises -> Int:
        return self.overlay._refresh(self.plane,left,top,right,bottom)

    def preparing(self) -> Bool:
        return Bool(self._snapshot)

    def busy(self) -> Bool:
        return self.preparing() or self.plane.painting_mask() or Bool(self._paint)

    def changed(self) -> Bool:
        return self._trimmed or self._cursor > 0

    def selection(self) raises -> PixelMarquee:
        if self.busy():
            raise Error("Finish the selection stroke first")
        return self.plane.mask.selection(0,0)

    def begin(mut self, adding: Bool) raises:
        if self.busy():
            raise Error("Finish the selection stroke first")
        self.plane.begin()
        self.plane.begin_mask(adding)
        self._adding = adding

    def cancel_stroke(mut self):
        self._paint = None
        self.plane.cancel()

    def end(mut self) raises:
        """Freeze the stroke. Call advance until ready before the next mark."""
        if self._paint:
            raise Error("Selection stroke already ended")
        var stroke = self.plane.seal_mask()
        if not stroke.tiles():
            self.cancel_stroke()
            return
        self._paint = MaskPaint(self.plane.mask,stroke,self._adding,CHANNEL_BYTES)

    def retained_bytes(self) -> Int:
        """Current and parked tile payload, excluding directory overhead.

        At rest these share 8 MiB. A live stroke and its uncommitted delta
        can each use one additional channel while preparing a change.
        """
        var total = self.plane.mask.payload_bytes()
        for i in range(len(self._history)):
            total += self._history[i].payload_bytes()
        return total

    def advance(mut self, steps: Int) raises -> Bool:
        """Bound work by snapshot rows or stroke tiles. Drop a failed snapshot."""
        if self._snapshot:
            if not self._snapshot.value().advance(steps):
                return False
            var snap = self._snapshot.take()
            var region = snap^.finish()
            self.plane.install_mask(LayerMask(region.channel))
        if not self._paint:
            return not self.plane.painting_mask()
        try:
            if not self._paint.value().advance(steps):
                return False
            var job = self._paint.take()
            var delta = job^.finish(self.plane.mask)
            self.plane.cancel()
            if not delta.count():
                return True
            while len(self._history) > self._cursor:
                _ = self._history.pop()
            self.plane._exchange_paint(delta)
            self._history.append(delta^)
            self._cursor += 1
            while self._cursor > MAX_STROKES or self.retained_bytes() > 2*CHANNEL_BYTES:
                _ = self._history.pop(0)
                self._cursor -= 1
                self._trimmed = True
            return True
        except error:
            self.cancel_stroke()
            raise error^

    def can_undo(self) -> Bool:
        return not self.busy() and self._cursor > 0

    def can_redo(self) -> Bool:
        return not self.busy() and self._cursor < len(self._history)

    def undo(mut self) -> Bool:
        if not self.can_undo():
            return False
        self._cursor -= 1
        self.plane._exchange_paint(self._history[self._cursor])
        return True

    def redo(mut self) -> Bool:
        if not self.can_redo():
            return False
        self.plane._exchange_paint(self._history[self._cursor])
        self._cursor += 1
        return True
