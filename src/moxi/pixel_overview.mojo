"""Bound the RGBA upload for minified 64-pixel tiles, after masking and effects."""
from .pixel_kernel import ColorSum
from .pixel_scale import _color
from .pixel_tiles import TILE_BYTES, TILE_SIDE, _store


def overview_step(scale: Float32) -> Int:
    # Keep at least two samples per logical point for high-density screens.
    # All tiles use the same lattice, including zero-padded document edges.
    var step = 1
    while step < TILE_SIDE and scale*Float32(step) <= 0.25:
        step *= 2
    return step


def _block[lanes: Int](source: List[UInt8], first: Int, step: Int) -> UInt32:
    # Each group ends inside the block. The small block is exactly two
    # pairs. Every larger power-of-two block has complete groups of four.
    var acc = SIMD[DType.int32,lanes*4](0)
    for j in range(step):
        var base = first+j*TILE_SIDE*4
        for i in range(0,step,lanes):
            var raw = source.unsafe_ptr().unsafe_load[width=lanes*4](base+4*i)
            var rgba = raw.cast[DType.uint16]()
            var alpha = SIMD[DType.uint16,lanes*4](0)
            comptime for p in range(lanes):
                comptime for k in range(4):
                    alpha[p*4+k] = rgba[p*4+3]
                rgba[p*4+3] = 1
            # Each product fits in 16 bits. Widen before accumulating.
            acc += (rgba*alpha).cast[DType.int32]()
    # Even a full tile fits in 32 bits (64*64*255*255 per channel).
    var total = ColorSum(0)
    comptime for p in range(lanes):
        comptime for c in range(4):
            total[c] += acc[4*p+c]
    return _color(total.cast[DType.int64](),step*step,0)


struct TileOverview(Movable):
    """One reusable buffer per presentation pass, never part of the document."""
    var side: Int
    var data: List[UInt8]

    def __init__(out self, scale: Float32):
        var step = overview_step(scale)
        self.side = TILE_SIDE//step
        self.data = List[UInt8]()
        if step > 1:
            self.data = List[UInt8](length=self.side*self.side*4,fill=0)

    def reduce(mut self, source: List[UInt8]):
        assert len(source) == TILE_BYTES and self.side < TILE_SIDE
        assert 0 < self.side and TILE_SIDE%self.side == 0
        var step = TILE_SIDE//self.side
        for y in range(self.side):
            for x in range(self.side):
                var first = (y*TILE_SIDE+x)*step*4
                var color = (_block[2](source,first,2) if step == 2
                             else _block[4](source,first,step))
                _store(self.data,(y*self.side+x)*4,color)
