"""Centered whole-degree rotation with bounded, shared RGBA and mask gathers."""
from .pixel_kernel import weighted
from .pixel_lasso import MaskRow, MASK_SPAN
from .pixel_scale import _color
from .pixel_tiles import PixelPlane, TileBounds, TILE_SIDE, MAX_SIDE


# Signed 40-bit fractional coordinates leave space for doubled pixel
# centers and both axes even at MAX_SIDE. Quantize only the filter taps.
comptime _ONE = 1 << 40
comptime _STEP = 2*_ONE
comptime _PHASE = 1 << 14
comptime _AREA = _PHASE*_PHASE
# A rotated 64x64 grid spans at most ceil(63*sqrt(2))+2 source taps.
comptime _SIDE = 96


def _sine(angle: Int) -> Int:
    # round(2^60 * sin(i*pi/180)), i = 0..90. Identical replay on all hosts.
    var quarter: List[Int] = [
        0,20121254688683129,40236380248269115,60339249416652910,80423738665144958,
        100483730063757353,120513113144784577,140505786764111158,160455660959679271,180356658806550176,
        200202718267994420,219987794042046953,239705859402964666,259350908037025434,278916955872109463,
        298398042900505626,317788234994387546,337081625713406416,356272338103849953,375354526488819420,
        394322378248879447,413170115592638214,431891997316718680,450482320554584749,468935422513689663,
        487245682200417466,505407522132292112,523415410036932657,541263860537237022,558947436822280990,
        576460752303423488,593798472255113663,610955315439899965,627926055717146238,644705523634964778,
        661288608004881463,677670257458753271,693845481987463950,709809354460929138,725557012128947911,
        741083658102443606,756384562814642698,771455065461746661,786290575422657948,800886573657327654,
        815238614083298888,829342324930026563,843193410070561051,856787650330190070,870120904771640173,
        883189111956446361,895988291182105575,908514543694637246,920764053876181524,932733090407273441,
        944418007403438966,955815245525766734,966921333065117160,977732886999638672,988246614025268939,
        998459311558907194,1008367868713952068,1017969267247907787,1027260582481770070,1036238984190911692,
        1044901737467196319,1053246203552058017,1061269840640292681,1068970204654316517,1076344949988655751,
        1083391830224440781,1090108698813687127,1096493509733154735,1102544318107586485,1108259280802136027,
        1113636656983804515,1118674808651715199,1123372201136064364,1127727403565596613,1131739089303462118,
        1135406036351323053,1138727127721586125,1141701351777647818,1144327802542048700,1146605679972442934,
        1148534290205298929,1150113045767256890,1151341465754078895,1152219175977136987,1152745909077394653,
        1152921504606846976,
    ]
    var a = angle%360
    if a >= 180:
        a -= 180
        return -quarter[min(a,180-a)]
    return quarter[min(a,180-a)]


def _extent(w: Int, h: Int, c: Int, s: Int) -> Int:
    # Keep all 60 fractional bits until the ceiling. Split the product
    # so even million-pixel sides fit in a signed 64-bit accumulator.
    comptime HALF = 1 << 30
    var high = (c//HALF)*w+(s//HALF)*h
    var low = (c%HALF)*w+(s%HALF)*h
    return (high+(low+HALF-1)//HALF+HALF-1)//HALF


def _coordinate(value: Int) -> Int:
    var rounded = (abs(value)+(1 << 19)) >> 20
    return -rounded if value < 0 else rounded


struct PixelRotation(Movable):
    var width: Int
    var height: Int
    var _w: Int
    var _h: Int
    var _c: Int
    var _s: Int
    var _nearest: Bool
    var _patch: List[UInt32]
    var _span: List[UInt32]
    var row: List[UInt32]
    var _u: Int
    var _v: Int
    var _left: Int
    var _top: Int
    var _pad: UInt32

    def __init__(out self, w: Int, h: Int, degrees: Int, nearest: Bool) raises:
        comptime assert TILE_SIDE == 64
        if not -180 <= degrees <= 180 or not degrees:
            raise Error("Choose a nonzero rotation between -180 and 180 degrees")
        self._w = w
        self._h = h
        var c = _sine(450+degrees)
        var s = _sine(360+degrees)
        self.width = _extent(w,h,abs(c),abs(s))
        self.height = _extent(w,h,abs(s),abs(c))
        self._c = _coordinate(c)
        self._s = _coordinate(s)
        if self.width > MAX_SIDE or self.height > MAX_SIDE:
            raise Error("Rotated layer exceeds the layer limit")
        self._nearest = nearest
        self._patch = List[UInt32](length=_SIDE*_SIDE,fill=0)
        self._span = List[UInt32](length=_SIDE,fill=0)
        self.row = List[UInt32](length=TILE_SIDE,fill=0)
        self._u = 0
        self._v = 0
        self._left = 0
        self._top = 0
        self._pad = 0

    def project(self, box: TileBounds) -> TileBounds:
        # Forward map a stored tile including one extra source cell of
        # bilinear support. All coordinates below are in half pixels.
        var x = box.x+box.right-self._w
        var y = box.y+box.bottom-self._h
        var u = self.width*_ONE+x*self._c-y*self._s
        var v = self.height*_ONE+x*self._s+y*self._c
        var w = box.right-box.x+2
        var h = box.bottom-box.y+2
        var du = w*abs(self._c)+h*abs(self._s)
        var dv = w*abs(self._s)+h*abs(self._c)
        return TileBounds(max(0,(u-du)//_STEP),max(0,(v-dv)//_STEP),
                          min(self.width,(u+du+_STEP-1)//_STEP),
                          min(self.height,(v+dv+_STEP-1)//_STEP))

    def gather[mask: Bool](mut self, source: PixelPlane, x: Int, y: Int) raises:
        # Inverse map the first output pixel center. Read the enclosing
        # source patch in contiguous spans, even across tile boundaries.
        var a = 2*x+1-self.width
        var b = 2*y+1-self.height
        var u = (self._w-1)*_ONE+a*self._c+b*self._s
        var v = (self._h-1)*_ONE-a*self._s+b*self._c
        var dx = 2*(min(TILE_SIDE,self.width-x)-1)
        var dy = 2*(min(TILE_SIDE,self.height-y)-1)
        var left = (u+min(0,dx*self._c)+min(0,dy*self._s))//_STEP
        var top = (v+min(0,-dx*self._s)+min(0,dy*self._c))//_STEP
        var right = (u+max(0,dx*self._c)+max(0,dy*self._s))//_STEP+2
        var bottom = (v+max(0,-dx*self._s)+max(0,dy*self._c))//_STEP+2
        assert right-left <= _SIDE and bottom-top <= _SIDE
        self._u = u-left*_STEP
        self._v = v-top*_STEP
        var start = max(0,left)
        var n = min(self._w,right)-start
        var pad = UInt32(0)
        comptime if mask:
            if source.mask.channel.base:
                pad = 255
        self._left = left*_STEP
        self._top = top*_STEP
        self._pad = pad
        for sy in range(top,bottom):
            var offset = (sy-top)*_SIDE
            for i in range(right-left):
                self._patch[offset+i] = pad
            if n <= 0:
                continue
            var pos = offset+start-left
            comptime if mask:
                # Extend coverage by one cell at the layer edge. Color
                # already fades to transparent there. Beyond the filter's
                # reach leave the channel's sparse background unchanged.
                if sy < -1 or sy > self._h:
                    continue
                var samples = MaskRow(0)
                for i in range(0,n,MASK_SPAN):
                    var count = min(MASK_SPAN,n-i)
                    source.mask.channel._row(start+i,max(0,min(sy,self._h-1)),0,count,samples)
                    for j in range(count):
                        self._patch[pos+i+j] = UInt32(samples[j])
                if left < 0:
                    self._patch[pos-1] = self._patch[pos]
                if right > self._w:
                    self._patch[pos+n] = self._patch[pos+n-1]
            else:
                if 0 <= sy < self._h:
                    source.committed_span(start,sy,n,self._span)
                    for i in range(n):
                        self._patch[pos+i] = self._span[i]

    def sample_row[mask: Bool](mut self, count: Int):
        var u = self._u
        var v = self._v
        ref p = self._patch
        for i in range(count):
            var k = (v//_STEP)*_SIDE+u//_STEP
            var fx = (u%_STEP)//(_STEP//_PHASE)
            var fy = (v%_STEP)//(_STEP//_PHASE)
            var nearest = p[k+Int(fx >= _PHASE//2)+_SIDE*Int(fy >= _PHASE//2)]
            if self._nearest or (not fx and not fy):
                self.row[i] = nearest
            else:
                var a = (_PHASE-fx)*(_PHASE-fy)
                var b = fx*(_PHASE-fy)
                var c = (_PHASE-fx)*fy
                var d = fx*fy
                comptime if mask:
                    var total = Int(p[k])*a+Int(p[k+1])*b+Int(p[k+_SIDE])*c+Int(p[k+_SIDE+1])*d
                    self.row[i] = UInt32((total+_AREA//2)//_AREA)
                else:
                    var total = weighted(p[k]).cast[DType.int64]()*Int64(a)
                    total += weighted(p[k+1]).cast[DType.int64]()*Int64(b)
                    total += weighted(p[k+_SIDE]).cast[DType.int64]()*Int64(c)
                    total += weighted(p[k+_SIDE+1]).cast[DType.int64]()*Int64(d)
                    self.row[i] = _color(total,_AREA,nearest)
            comptime if mask:
                # Define the cutoff in layer coordinates, independent of
                # which neighboring tiles happen to have been queued.
                var reach = _ONE if self._nearest else _STEP
                if (not -reach <= u+self._left < (self._w-1)*_STEP+reach
                        or not -reach <= v+self._top < (self._h-1)*_STEP+reach):
                    self.row[i] = self._pad
            u += 2*self._c
            v -= 2*self._s
        self._u += 2*self._s
        self._v += 2*self._c
