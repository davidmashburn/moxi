"""Bound the RGBA upload for minified 64-pixel tiles, after masking and effects."""
from .pixel_kernel import ColorSum, weighted
from .pixel_scale import _color
from .pixel_tiles import TILE_BYTES, TILE_SIDE, _sample, _store


def overview_step(scale: Float32) -> Int:
    # Keep at least two samples per logical point for high-density screens.
    # All tiles use the same lattice, including zero-padded document edges.
    var step = 1
    while step < TILE_SIDE and scale*Float32(step) <= 0.25:
        step *= 2
    return step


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
        var step = TILE_SIDE//self.side
        for y in range(self.side):
            for x in range(self.side):
                # Each channel fits in 32 bits even for a single output
                # sample (64*64*255*255). Round once after summing the block.
                var total = ColorSum(0)
                for j in range(step):
                    var base = ((y*step+j)*TILE_SIDE+x*step)*4
                    for i in range(step):
                        total += weighted(_sample(source,base+i*4))
                var color = _color(total.cast[DType.int64](),step*step,0)
                _store(self.data,(y*self.side+x)*4,color)
