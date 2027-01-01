"""Resample a layer's finite mask independently of its straight color data."""
from .pixel_channel import PixelChannel, ChannelRef, SIDE
from .pixel_lasso import MaskRow, MASK_SPAN
from .pixel_mask import LayerMask
from .pixel_scale import _Axis, _SPAN


struct MaskSampler(Movable):
    """Gather one destination tile at a time. Keep the source default so
    a white background with a few holes stays sparse after a transform.
    """
    var source: LayerMask
    var _dest: PixelChannel
    var _budget: Int
    var _row: List[UInt32]
    var _columns: List[_Axis]
    var _totals: List[Int]
    var _scratch: List[UInt8]

    def __init__(out self, mask: LayerMask, width: Int, height: Int, budget: Int) raises:
        self.source = mask
        self._dest = PixelChannel(width,height,mask.channel.base)
        self._budget = budget
        self._row = List[UInt32](length=SIDE,fill=0)
        self._columns = List[_Axis](length=SIDE,fill=_Axis(0,1,1,True))
        self._totals = List[Int](length=SIDE,fill=0)
        self._scratch = List[UInt8](length=SIDE*SIDE,fill=0)

    def _write(mut self, x: Int, y: Int) raises:
        if (not self._dest.try_row(x,y,self._row)
                or self._dest.units*(SIDE*SIDE//8) > self._budget):
            raise Error("Not enough memory for the transformed layer mask")

    def axis(mut self, x: Int, y: Int, transpose: Bool, flip_x: Bool, flip_y: Bool,
            dx: Int, dy: Int) raises:
        comptime assert SIDE == MASK_SPAN
        var w = min(SIDE,self._dest.width-x)
        var h = min(SIDE,self._dest.height-y)
        var left = self._dest.width-x-w if flip_x else x
        var top = self._dest.height-y-h if flip_y else y
        var samples = MaskRow(0)
        if transpose:
            # A source row is a destination column. Read it contiguously,
            # including when its first sample is in the middle of a tile.
            for i in range(w):
                self.source.channel._row(top,left+i,0,h,samples)
                for j in range(h):
                    self._scratch[j*SIDE+i] = samples[j]
        for j in range(h):
            var v = h-1-j if flip_y else j
            if not transpose:
                self.source.channel._row(left+dx,top+v+dy,0,w,samples)
                # Channel reads outside the old plane return zero. New
                # margins inherit the sparse default, including portions
                # sharing a tile with a stored exception on a white mask.
                if self.source.channel.base:
                    ref data = self.source.channel._data.value()[]
                    if not 0 <= top+v+dy < data.height:
                        samples = MaskRow(255)
                    else:
                        for i in range(min(w,max(0,-left-dx))):
                            samples[i] = 255
                        for i in range(max(0,data.width-left-dx),w):
                            samples[i] = 255
            for i in range(w):
                var u = w-1-i if flip_x else i
                self._row[i] = UInt32(self._scratch[v*SIDE+u] if transpose else samples[u])
            self._write(x,y+j)

    def scale(mut self, x: Int, y: Int, width: Int, height: Int, nearest: Bool) raises:
        # The same pixel-center mapping, box support and integer rounding
        # as PixelScaler. Interpolate coverage as one scalar channel.
        comptime assert _SPAN <= SIDE*SIDE
        var w = min(SIDE,self._dest.width-x)
        ref columns = self._columns
        for i in range(w):
            columns[i] = _Axis(x+i,width,self._dest.width,nearest)
        var left = columns[0].first
        var count = columns[w-1].last-left+1
        if count > _SPAN:
            if not nearest:
                raise Error("Use the sparse sampler for a large reduction")
            for row in range(y,min(self._dest.height,y+SIDE)):
                var sy = _Axis(row,height,self._dest.height,True).nearest
                for i in range(w):
                    self._row[i] = UInt32(self.source.channel.coverage(columns[i].nearest,sy,0))
                self._write(x,row)
            return
        ref totals = self._totals
        var samples = MaskRow(0)
        for row in range(y,min(self._dest.height,y+SIDE)):
            var v = _Axis(row,height,self._dest.height,nearest)
            for i in range(w):
                totals[i] = 0
            for sy in range(v.first,v.last+1):
                for start in range(0,count,MASK_SPAN):
                    var n = min(MASK_SPAN,count-start)
                    self.source.channel._row(left+start,sy,0,n,samples)
                    for k in range(n):
                        self._scratch[start+k] = samples[k]
                for i in range(w):
                    var u = columns[i]
                    var sum = 0
                    for sx in range(u.first,u.last+1):
                        sum += u.weight(sx)*Int(self._scratch[sx-left])
                    totals[i] += sum*v.weight(sy)
            for i in range(w):
                var divisor = columns[i].total*v.total
                self._row[i] = UInt32((totals[i]+divisor//2)//divisor)
            self._write(x,row)

    def finish(deinit self) raises -> LayerMask:
        return LayerMask(ChannelRef(self._dest^),self.source.enabled)
