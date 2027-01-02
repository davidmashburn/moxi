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


def _block(source: List[UInt8], first: Int, step: Int) -> UInt32:
    # The remaining power-of-two blocks have complete groups of four.
    comptime lanes = 4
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


def _halve[lanes: Int](source: List[UInt8], mut dest: List[UInt8]):
    """Reduce adjacent 2×2 blocks together, preserving exact byte rounding."""
    comptime side = TILE_SIDE//2
    comptime assert side%lanes == 0
    for y in range(side):
        for x in range(0,side,lanes):
            var total = SIMD[DType.uint32,4*lanes](0)
            comptime for row in range(2):
                var base = ((2*y+row)*TILE_SIDE+2*x)*4
                var raw = source.unsafe_ptr().unsafe_load[width=8*lanes](base)
                var rgba = raw.cast[DType.uint16]()
                var alpha = SIMD[DType.uint16,8*lanes](0)
                comptime for p in range(2*lanes):
                    comptime for c in range(4):
                        alpha[4*p+c] = rgba[4*p+3]
                    rgba[4*p+3] = 1
                var weighted = (rgba*alpha).cast[DType.uint32]()
                comptime for p in range(lanes):
                    comptime for c in range(4):
                        total[4*p+c] += weighted[8*p+c]+weighted[8*p+4+c]
            var divisor = SIMD[DType.uint32,4*lanes](4)
            comptime for p in range(lanes):
                var mass = max(UInt32(1),total[4*p+3])
                comptime for c in range(3):
                    divisor[4*p+c] = mass
            # Every biased numerator is below 2^18. A nonintegral quotient
            # is at least 1/1020 from an integer, well beyond Float32 error.
            var biased = total+(divisor >> 1)
            var result = biased.cast[DType.float32]()/divisor.cast[DType.float32]()
            dest.unsafe_ptr().unsafe_store[width=4*lanes]((y*side+x)*4,result.cast[DType.uint8]())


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
        # Protect full-width loads and stores even with assertions disabled.
        if (len(source) != TILE_BYTES or self.side <= 0 or self.side >= TILE_SIDE
            or TILE_SIDE%self.side != 0 or len(self.data) != self.side*self.side*4):
            assert False, "invalid overview buffer"
            return
        var step = TILE_SIDE//self.side
        if step == 2:
            _halve[4](source,self.data)
            return
        for y in range(self.side):
            for x in range(self.side):
                var first = (y*TILE_SIDE+x)*step*4
                var color = _block(source,first,step)
                _store(self.data,(y*self.side+x)*4,color)
