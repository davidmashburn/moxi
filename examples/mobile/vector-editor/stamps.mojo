"""A replaceable stamp stores only selected author geometry in page coordinates."""
from moxi.host_preferences import PRESET_LIMIT
from moxi_vector.archive import _put, _unsigned
from moxi_vector.affine import Affine
from moxi_vector.studio import Studio
import replica
from transform import TransformLimits, selection_bounds, stage_transform, encode_transform

comptime OBJECTS = 256
comptime VERSION = UInt8(1)
comptime TRAILER = 5


def _checksum(data: List[UInt8], size: Int) -> UInt32:
    var value = UInt32(2166136261)
    for i in range(size):
        value = (value ^ UInt32(data[i]))*16777619
    return value


def capture(book: Studio, slots: List[Int]) raises -> List[UInt8]:
    var limits = TransformLimits(OBJECTS,replica.COPY_POINTS,PRESET_LIMIT-TRAILER)
    # Saving a preset needs no extra slots in the source document.
    var batch = stage_transform(book,slots,Affine(0),limits,replacing=True,allow_identity=True)
    var data = encode_transform(batch,0,limits)
    data.append(VERSION)
    var check = _checksum(data,len(data))
    _put(data,UInt64(check),4)
    return data^


struct Stamp(Movable):
    var source: Studio
    var slots: List[Int]
    var span: Float64
    var cost: Int
    var cx: Float64
    var cy: Float64

    def __init__(out self, data: List[UInt8]) raises:
        var n = len(data)
        if (not replica.HEADER+TRAILER < n <= PRESET_LIMIT or data[n-TRAILER] != VERSION
                or data[1] != 0 or _unsigned(data,2,4) > OBJECTS
                or UInt64(_checksum(data,n-4)) != _unsigned(data,n-4,4)):
            raise Error("Invalid stamp")
        var frame = data.copy()
        for _ in range(TRAILER):
            _ = frame.pop()
        self.source = Studio()
        replica.decode(self.source,frame)
        self.slots = List[Int]()
        for i in range(len(self.source.marks)):
            self.slots.append(i)
        var bounds = selection_bounds(self.source,self.slots)
        self.span = max(bounds.x1-bounds.x0,bounds.y1-bounds.y0)
        self.cost = self.source.curve_knots_used
        for slot in self.slots:
            ref mark = self.source.marks[slot]
            if mark.curve < 0:
                self.cost += len(mark.points)
        self.cx = bounds.x0+(bounds.x1-bounds.x0)/2
        self.cy = bounds.y0+(bounds.y1-bounds.y0)/2

    def place(self, x: Float64, y: Float64, scale: Float64, angle: Float64) raises -> Studio:
        var t = Affine(angle,scale,self.cx,self.cy,translate_x=x-self.cx,translate_y=y-self.cy)
        return stage_transform(self.source,self.slots,t,allow_identity=True)
