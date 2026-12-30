"""Lossless whole-layer flips and quarter turns on a sparse pixel grid."""
from std.collections import Dict, List
from .pixel_tiles import PixelPlane, TILE_SIDE, MAX_SIDE


comptime FLIP_X = 0
comptime FLIP_Y = 1
comptime LEFT = 2
comptime RIGHT = 3
comptime _STRIDE = MAX_SIDE//TILE_SIDE


struct PixelTurn(Movable):
    """Build each occupied destination tile at most once, from committed
    pixels. The caller keeps the source stable until the job is discarded.
    """
    var kind: Int
    var result: PixelPlane
    var shift: Int
    var _width: Int
    var _height: Int
    var _keys: List[Int]
    var _cursor: Int
    var _seen: Dict[Int,Bool]
    var _dest: List[Int]

    def __init__(out self, source: PixelPlane, kind: Int, budget: Int) raises:
        if not FLIP_X <= kind <= RIGHT or not source.tile_count():
            raise Error("Choose a pixel layer with content to transform")
        self.kind = kind
        self._width = source.width
        self._height = source.height
        var turn = kind == LEFT or kind == RIGHT
        # Use a whole-pixel center. A second turn reverses the half-pixel
        # tie exactly when one dimension is odd and the other is even.
        self.shift = source.width//2-source.height//2 if turn else 0
        self.result = PixelPlane(source.height if turn else source.width,
                                 source.width if turn else source.height,budget)
        self._keys = source.stored_keys()
        self._seen = Dict[Int,Bool]()
        self._dest = List[Int]()
        self._cursor = 0

    def _schedule(mut self, x: Int, y: Int):
        var u = self._width-1-x if self.kind == FLIP_X else x
        var v = self._height-1-y if self.kind == FLIP_Y else y
        if self.kind == LEFT:
            u = y
            v = self._width-1-x
        elif self.kind == RIGHT:
            u = self._height-1-y
            v = x
        var key = (v//TILE_SIDE)*_STRIDE+u//TILE_SIDE
        if key not in self._seen:
            self._seen[key] = True
            self._dest.append(key)

    def advance(mut self, source: PixelPlane, tiles: Int) raises -> Bool:
        if source.width != self._width or source.height != self._height:
            raise Error("Pixel layer changed during transform")
        for _ in range(tiles):
            if not len(self._dest):
                if self._cursor == len(self._keys):
                    break
                var box = source.stored_bounds(self._keys[self._cursor])
                self._cursor += 1
                # A transformed source tile overlaps at most four tiles.
                self._schedule(box.x,box.y)
                self._schedule(box.right-1,box.y)
                self._schedule(box.x,box.bottom-1)
                self._schedule(box.right-1,box.bottom-1)
                # An adjacent tile can map entirely into destinations that
                # were already gathered from both sides of a source seam.
                if not len(self._dest):
                    continue
            var key = self._dest.pop()
            var x = key%_STRIDE*TILE_SIDE
            var y = key//_STRIDE*TILE_SIDE
            var swap_axes = self.kind == LEFT or self.kind == RIGHT
            var reverse_x = self.kind == FLIP_X or self.kind == RIGHT
            self.result.copy_axis_tile(source,x,y,swap_axes,reverse_x)
        return self._cursor == len(self._keys) and not len(self._dest)

    def finish(deinit self) raises -> PixelPlane:
        if self._cursor != len(self._keys) or len(self._dest) or not self.result.tile_count():
            raise Error("Incomplete pixel transform")
        return self.result^
