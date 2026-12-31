"""Bounded inverse sampling shared by whole-layer color and mask warps."""
from .pixel_lasso import MaskRow
from .pixel_scale import blend_four
from .pixel_tiles import MAX_SIDE, TILE_SIDE, PixelPlane
from .pixel_warp import PHASE, PixelWarp


# One cache holds 128 aligned runs, independent of the input footprint.
# Keep neighboring rows in distinct slots for bilinear interpolation.
comptime _RUN = 16
comptime _ROWS = 32
comptime _SLOTS = _ROWS*(TILE_SIDE//_RUN)
comptime _AREA = PHASE*PHASE
comptime MAX_FANOUT = 256


struct WarpSampler(Movable):
    var geometry: PixelWarp
    var scheduling_limit: Int
    var _nearest: Bool
    var _keys: List[Int]
    var _cells: List[UInt32]
    var _span: List[UInt32]
    var row: List[UInt32]

    def __init__(out self, warp: PixelWarp, nearest: Bool, budget: Int):
        self.geometry = warp
        self._nearest = nearest
        # Bound the directory even when projected support boxes cover
        # mostly empty space and consume no destination tile payload.
        self.scheduling_limit = max(8192,budget//2048)
        self._keys = List[Int](length=_SLOTS,fill=-1)
        self._cells = List[UInt32](length=_RUN*_SLOTS,fill=0)
        self._span = List[UInt32](length=_RUN,fill=0)
        self.row = List[UInt32](length=TILE_SIDE,fill=0)

    def _read[mask: Bool](mut self, src: PixelPlane, var x: Int, var y: Int) raises -> UInt32:
        comptime if mask:
            # Extend only the mask. Color already fades to transparent.
            x = max(0,min(x,src.width-1))
            y = max(0,min(y,src.height-1))
        else:
            if not src.contains(x,y):
                return 0
        var start = x//_RUN*_RUN
        var slot = (y%_ROWS)*(TILE_SIDE//_RUN)+(x%TILE_SIDE)//_RUN
        var key = (y*MAX_SIDE+start)*2+Int(mask)
        var base = slot*_RUN
        if self._keys[slot] != key:
            var count = min(_RUN,src.width-start)
            comptime if mask:
                var samples = MaskRow(0)
                src.mask.channel._row(start,y,0,count,samples)
                for i in range(count):
                    self._cells[base+i] = UInt32(samples[i])
            else:
                src.committed_span(start,y,count,self._span)
                for i in range(count):
                    self._cells[base+i] = self._span[i]
            self._keys[slot] = key
        return self._cells[base+x-start]

    def _sample[mask: Bool](mut self, src: PixelPlane, u: Int, v: Int) raises -> UInt32:
        var reach = 0 if self._nearest else PHASE//2
        if not (-reach <= u < src.width*PHASE+reach and -reach <= v < src.height*PHASE+reach):
            comptime if mask:
                return 255 if src.mask.channel.base else 0
            else:
                return 0
        if self._nearest:
            return self._read[mask](src,u//PHASE,v//PHASE)
        var x = (u-PHASE//2)//PHASE
        var y = (v-PHASE//2)//PHASE
        var fx = (u-PHASE//2)%PHASE
        var fy = (v-PHASE//2)%PHASE
        var p = self._read[mask](src,x,y)
        if not fx and not fy:
            return p
        var q = self._read[mask](src,x+1,y)
        var r = self._read[mask](src,x,y+1)
        var s = self._read[mask](src,x+1,y+1)
        var a = (PHASE-fx)*(PHASE-fy)
        var b = fx*(PHASE-fy)
        var c = (PHASE-fx)*fy
        var d = fx*fy
        comptime if mask:
            return UInt32((Int(p)*a+Int(q)*b+Int(r)*c+Int(s)*d+_AREA//2)//_AREA)
        else:
            var hidden = (p if fx < PHASE//2 else q) if fy < PHASE//2 else (r if fx < PHASE//2 else s)
            return blend_four(p,q,r,s,a,b,c,d,_AREA,hidden)

    def sample_row[mask: Bool](mut self, source: PixelPlane, x: Int, y: Int, n: Int) raises:
        for i in range(n):
            var u,v = self.geometry.taps(x+i,y,self._nearest)
            self.row[i] = self._sample[mask](source,u,v)
