"""Incremental disk dilation, erosion and smooth borders of page selections."""
from std.collections import List
from .pixel_channel import PixelChannel, LIMIT, SIDE, MAX_CHANNEL_TILES
from .pixel_lasso import MASK_SPAN, MaskRow
from .pixel_marquee import PixelMarquee


comptime SNAPSHOT = -1
comptime GROW = 0
comptime SHRINK = 1
comptime BORDER = 2
comptime MAX_RADIUS = 32
comptime _LANES = 16
comptime _Line = SIMD[DType.uint8,_LANES]
# One tile plus the two halos and enough padding for the last vector.
comptime _PITCH = SIDE+2*MAX_RADIUS+_LANES


@fieldwise_init
struct _Band(ImplicitlyCopyable):
    var left: Int
    var right: Int


struct _Disk(Movable):
    """For each source row, cache extrema over 1, 2, 4, ... adjacent cells.

    A disk cuts each row in an interval. Two overlapping power-of-two
    spans cover it exactly, since counting a value twice cannot affect an
    extremum. The scratch space is reused for every output tile.
    """
    var _low: List[UInt8]
    var _high: List[UInt8]
    var _bands: List[_Band]
    var _stride: Int
    var _radius: Int
    var _mode: Int

    def __init__(out self, mode: Int, radius: Int):
        comptime assert SIDE == MASK_SPAN and SIDE%_LANES == 0
        self._mode = mode
        self._radius = radius
        self._bands = List[_Band]()
        self._stride = _PITCH
        for dy in range(-radius,radius+1):
            var half = 0
            while (half+1)*(half+1)+dy*dy <= radius*radius:
                half += 1
            var length = 1
            var level = 0
            while length*2 <= 2*half+1:
                length *= 2
                level += _PITCH
            self._stride = max(self._stride,level+_PITCH)
            self._bands.append(_Band(level+radius-half,level+radius+half+1-length))
        var size = self._stride*(SIDE+2*radius) if radius else 0
        # At the largest radius both tables together occupy 252 KiB.
        self._low = List[UInt8](length=size,fill=0)
        self._high = List[UInt8](length=size,fill=0)

    def read(mut self, source: PixelMarquee, x: Int, y: Int, row: Int,
             width: Int, height: Int, extend: Bool) raises:
        """Load one padded row. Outside samples are zero or the nearest edge."""
        assert 0 <= row < SIDE+2*self._radius
        var start = row*self._stride
        var count = SIDE+2*self._radius
        var left = max(0,x)
        var right = min(width,x+count)
        var valid = extend or 0 <= y < height
        var v = min(max(y,0),height-1)
        if valid:
            var values = MaskRow(0)
            for u in range(left,right,MASK_SPAN):
                var n = min(right-u,MASK_SPAN)
                var level = source.row(u,v,n,values)
                for i in range(n):
                    self._low[start+u-x+i] = values[i] if level < 0 else UInt8(level)
        for i in range(count):
            if not valid or x+i < left or x+i >= right:
                var edge = min(max(x+i,left),right-1)
                self._low[start+i] = self._low[start+edge-x] if extend else 0
            self._high[start+i] = self._low[start+i]

        # The rightmost vector can extend into padding. Entries beyond
        # the last complete interval are never queried by the disk.
        var offset = 0
        var half = 1
        while offset+_PITCH < self._stride:
            for i in range(0,count-2*half+1,_LANES):
                var a = start+offset+i
                if self._mode != GROW:
                    var l = self._low.unsafe_ptr().unsafe_load[width=_LANES](a)
                    var r = self._low.unsafe_ptr().unsafe_load[width=_LANES](a+half)
                    self._low.unsafe_ptr().unsafe_store[width=_LANES](a+_PITCH,l.lt(r).select(l,r))
                if self._mode != SHRINK:
                    var l = self._high.unsafe_ptr().unsafe_load[width=_LANES](a)
                    var r = self._high.unsafe_ptr().unsafe_load[width=_LANES](a+half)
                    self._high.unsafe_ptr().unsafe_store[width=_LANES](a+_PITCH,l.gt(r).select(l,r))
            offset += _PITCH
            half *= 2

    def write(self, row: Int, mut values: List[UInt32]):
        # The last output reads at most SIDE+2*radius rows. Each band
        # covers a subset of that row's SIDE+2*radius unpadded columns.
        assert 0 <= row < SIDE and len(values) >= SIDE
        for i in range(0,SIDE,_LANES):
            var lo = _Line(255)
            var hi = _Line(0)
            for j in range(len(self._bands)):
                var start = (row+j)*self._stride+i
                var a = start+self._bands[j].left
                var b = start+self._bands[j].right
                if self._mode != GROW:
                    var l = self._low.unsafe_ptr().unsafe_load[width=_LANES](a)
                    var r = self._low.unsafe_ptr().unsafe_load[width=_LANES](b)
                    lo = l.lt(lo).select(l,lo)
                    lo = r.lt(lo).select(r,lo)
                if self._mode != SHRINK:
                    var l = self._high.unsafe_ptr().unsafe_load[width=_LANES](a)
                    var r = self._high.unsafe_ptr().unsafe_load[width=_LANES](b)
                    hi = l.gt(hi).select(l,hi)
                    hi = r.gt(hi).select(r,hi)
            var result = hi if self._mode == GROW else lo if self._mode == SHRINK else hi-lo
            values.unsafe_ptr().unsafe_store[width=_LANES](i,result.cast[DType.uint32]())


@fieldwise_init
struct _Box(ImplicitlyCopyable):
    """Half-open tile indices."""
    var x: Int
    var y: Int
    var right: Int
    var bottom: Int


struct SelectionFilter(Movable):
    """Freeze a composed marquee on the page. Drop before finish to cancel.

    Walk tiles depth first, skipping whole uniform rectangles. Classify
    up to 64 large regions first to detect an obvious full or empty base.
    Retry with a full page only if both options were still possible.
    """
    var _source: PixelMarquee
    var _mode: Int
    var _radius: Int
    var _extend: Bool
    var _disk: _Disk
    var _stack: List[_Box]
    var _data: PixelChannel
    var _full: Bool
    var _failed: Bool
    var _probe: Int
    var _empty_tiles: Int
    var _full_tiles: Int
    var _values: List[UInt32]
    var _x: Int
    var _y: Int
    var _row: Int
    var _end: Int
    var _level: Int

    def __init__(out self, source: PixelMarquee, width: Int, height: Int,
                 mode: Int, radius: Int, extend: Bool = False) raises:
        var valid = (mode == SNAPSHOT and radius == 0) or (GROW <= mode <= BORDER and 1 <= radius <= MAX_RADIUS)
        if not source.active() or not 0 < width <= LIMIT or not 0 < height <= LIMIT or not valid:
            raise Error("Invalid selection filter")
        self._source = source
        self._mode = mode
        self._radius = radius
        self._extend = extend
        self._disk = _Disk(mode,radius)
        self._stack = List[_Box]()
        self._data = PixelChannel(width,height,False)
        self._full = False
        self._failed = False
        self._probe = 0
        self._empty_tiles = 0
        self._full_tiles = 0
        self._values = List[UInt32](length=SIDE,fill=0)
        self._x = 0
        self._y = 0
        self._row = 0
        self._end = 0
        self._level = 0
        self._start()
        var grid = self._stack[0]
        if grid.right*grid.bottom > MAX_CHANNEL_TILES or mode == SNAPSHOT:
            self._probe = min(8,grid.right)*min(8,grid.bottom)

    def _start(mut self):
        self._stack.clear()
        self._stack.append(_Box(0,0,(self._data.width+SIDE-1)//SIDE,
                                (self._data.height+SIDE-1)//SIDE))
        self._end = 0
        self._row = 0

    def _retry(mut self) raises:
        if self._full or self._empty_tiles > MAX_CHANNEL_TILES:
            raise Error("Selection mask exceeds memory limit")
        self._full = True
        self._data = PixelChannel(self._data.width,self._data.height,True)
        self._start()

    def _uniform(self, x: Int, y: Int, right: Int, bottom: Int) -> Int:
        var w = self._data.width
        var h = self._data.height
        var r = self._radius
        var level = self._source.uniform(max(x-r,0),max(y-r,0),min(right+r,w),min(bottom+r,h))
        if level == 255 and self._mode != GROW:
            if not self._extend and (x < r or y < r or right+r > w or bottom+r > h):
                level = -1
            elif self._mode == BORDER:
                level = 0
        return level

    def _survey(mut self) raises:
        # Count only proven uniform tiles. An unknown region cannot rule
        # out an encoding even when all its sample points agree.
        self._probe -= 1
        var grid = self._stack[0]
        var cols = min(8,grid.right)
        var rows = min(8,grid.bottom)
        var u = self._probe%cols
        var v = self._probe//cols
        var x = u*grid.right//cols
        var y = v*grid.bottom//rows
        var right = (u+1)*grid.right//cols
        var bottom = (v+1)*grid.bottom//rows
        var level = self._uniform(x*SIDE,y*SIDE,min(self._data.width,right*SIDE),
                                  min(self._data.height,bottom*SIDE))
        if level == 0:
            self._empty_tiles += (right-x)*(bottom-y)
        elif level == 255:
            self._full_tiles += (right-x)*(bottom-y)
        # A proven majority of full tiles makes the full base no
        # larger than the empty one, even if every other tile is empty.
        if not self._probe and (self._full_tiles > MAX_CHANNEL_TILES
                                or 2*self._full_tiles > grid.right*grid.bottom):
            self._retry()

    def _next(mut self) raises:
        var box = self._stack.pop()
        var nx = box.right-box.x
        var ny = box.bottom-box.y
        var x = box.x*SIDE
        var y = box.y*SIDE
        var bottom = min(self._data.height,box.bottom*SIDE)
        var level = self._uniform(x,y,min(self._data.width,box.right*SIDE),bottom)
        var r = self._radius
        if level >= 0:
            if (level == 255) == self._full:
                return
            if self._data.units+nx*ny > MAX_CHANNEL_TILES:
                self._retry()
                return
        if nx > 1 and nx >= ny:
            var mid = box.x+nx//2
            self._stack.append(_Box(mid,box.y,box.right,box.bottom))
            self._stack.append(_Box(box.x,box.y,mid,box.bottom))
        elif ny > 1:
            var mid = box.y+ny//2
            self._stack.append(_Box(box.x,mid,box.right,box.bottom))
            self._stack.append(_Box(box.x,box.y,box.right,mid))
        else:
            self._x = x
            self._y = y
            self._level = level
            self._end = bottom-y
            # Negative indices count down the input rows to load, including
            # both halos. Nonnegative indices publish one filtered row.
            self._row = -(self._end+2*r) if level < 0 and r else 0

    def _step(mut self) raises:
        if self._probe:
            self._survey()
            return
        if self._row == self._end:
            self._next()
            return
        if self._row < 0:
            var i = self._end+2*self._radius+self._row
            self._disk.read(self._source,self._x-self._radius,self._y+i-self._radius,
                            i,self._data.width,self._data.height,self._extend)
        elif self._level < 0:
            if self._mode == SNAPSHOT:
                var row = MaskRow(0)
                var n = min(SIDE,self._data.width-self._x)
                var level = self._source.row(self._x,self._y+self._row,n,row)
                for i in range(n):
                    self._values[i] = UInt32(row[i]) if level < 0 else UInt32(level)
            else:
                self._disk.write(self._row,self._values)
            if not self._data.try_row(self._x,self._y+self._row,self._values):
                self._retry()
                return
        else:
            self._data.add(self._x,self._y+self._row,~UInt64(0))
        self._row += 1

    def ready(self) -> Bool:
        return not self._failed and not len(self._stack) and self._row == self._end

    def advance(mut self, steps: Int) raises -> Bool:
        """One step classifies one region, reads one row or writes one row."""
        if self._failed:
            raise Error("Selection filter stopped")
        try:
            for _ in range(steps):
                if self.ready():
                    return True
                self._step()
        except error:
            self._failed = True
            raise error^
        return self.ready()

    def finish(deinit self) raises -> PixelMarquee:
        if not self.ready():
            raise Error("Selection filter is incomplete")
        return PixelMarquee.from_channel(self._data^,0,0)
