"""Device-local snapshots of brush settings. No drawing or history dependencies."""
from moxi import app_host as h
from moxi import host_preferences as preferences
from moxi_vector.ink import ANGLE_DEGREES, ANGLE_ROUNDNESS, LINEAR_PRESSURE, MIN_MIDPOINT, MAX_MIDPOINT
from moxi_vector.wire import append_unsigned as _put, append_float64 as _put_float, read_unsigned as _unsigned, read_float64 as _float
from response_panel import Response

# Persisted tool IDs. Keep in sync with the preset bar.
comptime INK = 0
comptime SKETCH = 1
comptime TAPER = 2
comptime ANGLE = 3
comptime TILT_PRESET = 7
comptime BLOB_PRESET = 9
comptime STEADY_VERSION = UInt8(2)
comptime VERSION = UInt8(1)
comptime TAPER_VERSION = UInt8(3)
comptime STEADY_TAPER_VERSION = UInt8(4)
comptime CURVE_VERSION = UInt8(5)
comptime STEADY_CURVE_VERSION = UInt8(6)
comptime FILTER_VERSION = UInt8(7)
comptime STEADY_FILTER_VERSION = UInt8(8)
comptime TIP_VERSION = UInt8(9)
# Same layout as v9. Only Angle uses v10, including when its tips are default.
comptime ANGLE_VERSION = UInt8(10)
comptime STEADY_FLAG = UInt8(1)
comptime FILTER_FLAG = UInt8(2)
comptime BYTES = 44
comptime TAPER_BYTES = BYTES+2
comptime CURVE_BYTES = TAPER_BYTES+1
comptime TIP_BYTES = CURVE_BYTES+3
comptime COUNT = 4
comptime FIRST = 417
comptime STORE = FIRST+COUNT
comptime CLEAR = STORE+1
comptime EMPTY = -1
comptime UNAVAILABLE = -2


def supported(tool: Int) -> Bool:
    return INK <= tool <= ANGLE or tool == TILT_PRESET or tool == BLOB_PRESET


def checksum(data: List[UInt8], size: Int = BYTES) -> UInt32:
    return preferences.preference_checksum(data,size-4)


@fieldwise_init
struct Favorite(ImplicitlyCopyable):
    var tool: Int
    var color: UInt32
    var diameter: Float64
    var smooth: Float64
    var response: Response

    def validate(self) raises:
        var r = self.response
        if (not supported(self.tool) or not (self.color & 255) or not 1.0 <= self.diameter <= 24.0
                or not 0.0 <= self.smooth <= 1.0 or not 0.01 <= r.minimum <= 1.0
                or not -1.0 <= r.speed <= 1.0 or not -90 <= r.angle <= 90
                or not MIN_MIDPOINT <= r.midpoint <= MAX_MIDPOINT
                or not 5 <= r.roundness <= 100 or not r.taper.valid()):
            raise Error("Invalid brush settings")

    def encode(self) raises -> List[UInt8]:
        self.validate()
        var tips = self.tool == ANGLE or self.response.taper.custom_tips()
        var curved = tips or self.response.midpoint != LINEAR_PRESSURE or self.response.smooth_pressure
        var extended = curved or self.response.taper.enabled()
        var size = TIP_BYTES if tips else CURVE_BYTES if curved else TAPER_BYTES if extended else BYTES
        var data = List[UInt8](capacity=size)
        if tips:
            data.append(ANGLE_VERSION if self.tool == ANGLE else TIP_VERSION)
        elif self.response.smooth_pressure:
            data.append(STEADY_FILTER_VERSION if self.response.steady else FILTER_VERSION)
        elif curved:
            data.append(STEADY_CURVE_VERSION if self.response.steady else CURVE_VERSION)
        elif extended:
            data.append(STEADY_TAPER_VERSION if self.response.steady else TAPER_VERSION)
        else:
            data.append(STEADY_VERSION if self.response.steady else VERSION)
        data.append(UInt8(self.tool))
        data.append(UInt8(self.response.angle+90))
        data.append(UInt8(self.response.roundness))
        _put(data,UInt64(self.color),4)
        _put_float(data,self.diameter)
        _put_float(data,self.smooth)
        _put_float(data,self.response.minimum)
        _put_float(data,self.response.speed)
        if extended:
            data.append(UInt8(self.response.taper.start))
            data.append(UInt8(self.response.taper.end))
        if curved:
            data.append(UInt8(self.response.midpoint))
        if tips:
            data.append(UInt8(self.response.taper.start_tip))
            data.append(UInt8(self.response.taper.end_tip))
            var flags = UInt8(0)
            if self.response.steady:
                flags |= STEADY_FLAG
            if self.response.smooth_pressure:
                flags |= FILTER_FLAG
            data.append(flags)
        _put(data,UInt64(checksum(data,size)),4)
        return data^

    @staticmethod
    def decode(data: List[UInt8]) raises -> Self:
        var n = len(data)
        var old = n == BYTES and (data[0] == VERSION or data[0] == STEADY_VERSION)
        var extended = n == TAPER_BYTES and (data[0] == TAPER_VERSION or data[0] == STEADY_TAPER_VERSION)
        var curved = n == CURVE_BYTES and (data[0] == CURVE_VERSION or data[0] == STEADY_CURVE_VERSION)
        var filtered = n == CURVE_BYTES and (data[0] == FILTER_VERSION or data[0] == STEADY_FILTER_VERSION)
        var angled = n == TIP_BYTES and data[0] == ANGLE_VERSION and Int(data[1]) == ANGLE
        var tips = angled or (n == TIP_BYTES and data[0] == TIP_VERSION)
        if not (old or extended or curved or filtered or tips) or UInt64(checksum(data,n)) != _unsigned(data,n-4,4):
            raise Error("Unreadable brush")
        var r = Response()
        r.steady = (data[0] == STEADY_VERSION or data[0] == STEADY_TAPER_VERSION
                    or data[0] == STEADY_CURVE_VERSION or data[0] == STEADY_FILTER_VERSION)
        r.smooth_pressure = filtered
        if tips:
            r.taper.start_tip = Int(data[43])
            r.taper.end_tip = Int(data[44])
            var flags = data[45]
            if (flags & ~(STEADY_FLAG | FILTER_FLAG)) != 0 or (not angled and not r.taper.custom_tips()):
                raise Error("Noncanonical brush tips")
            r.steady = (flags & STEADY_FLAG) != 0
            r.smooth_pressure = (flags & FILTER_FLAG) != 0
        if curved or filtered or tips:
            r.midpoint = Int(data[42])
            if curved and r.midpoint == LINEAR_PRESSURE:
                raise Error("Noncanonical brush curve")
        if extended or curved or filtered or tips:
            r.taper.start = Int(data[40])
            r.taper.end = Int(data[41])
        r.angle = Int(data[2])-90
        r.roundness = Int(data[3])
        r.minimum = _float(data,24)
        r.speed = _float(data,32)
        var item = Self(Int(data[1]),UInt32(_unsigned(data,4,4)),_float(data,8),_float(data,16),r)
        item.validate()
        if item.tool == ANGLE and not angled:
            # Earlier Angle brushes ignored the stored Blob nib fields.
            # Only migrate after validating the entire original record.
            item.response.angle = ANGLE_DEGREES
            item.response.roundness = ANGLE_ROUNDNESS
        return item


@fieldwise_init
struct Mode(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime RECALL = Self(0)
    comptime STORE_SLOT = Self(1)
    comptime CLEAR_SLOT = Self(2)


struct Favorites(Movable):
    var tools: List[Int]
    var mode: Mode

    def __init__(out self):
        self.tools = List[Int](length=COUNT,fill=EMPTY)
        self.mode = Mode.RECALL

    def refresh(mut self) -> String:
        self.mode = Mode.RECALL
        var message = String("Moxi Ink")
        for slot in range(COUNT):
            try:
                var data = preferences.read(slot)
                self.tools[slot] = Favorite.decode(data).tool if len(data) else EMPTY
            except:
                self.tools[slot] = UNAVAILABLE
                message = "Favorite unavailable"
        return message

    def action(mut self, id: Int, current: Favorite, mut message: String) -> Optional[Favorite]:
        if id == STORE or id == CLEAR:
            var choice = Mode.STORE_SLOT if id == STORE else Mode.CLEAR_SLOT
            self.mode = Mode.RECALL if self.mode == choice else choice
            message = ("Choose a slot to save or replace" if self.mode == Mode.STORE_SLOT else
                       "Choose a favorite to clear" if self.mode == Mode.CLEAR_SLOT else "Moxi Ink")
            return None
        var slot = id-FIRST
        if not 0 <= slot < COUNT:
            return None
        var mode = self.mode
        self.mode = Mode.RECALL
        try:
            if mode == Mode.STORE_SLOT:
                preferences.write(slot,current.encode())
                self.tools[slot] = current.tool
                message = String("Saved favorite ",slot+1)
            elif mode == Mode.CLEAR_SLOT:
                preferences.write(slot,List[UInt8]())
                self.tools[slot] = EMPTY
                message = String("Cleared favorite ",slot+1)
            else:
                var item = Favorite.decode(preferences.read(slot))
                self.tools[slot] = item.tool
                message = String("Favorite ",slot+1)
                return item
        except:
            message = "Cannot read favorite" if mode == Mode.RECALL else "Cannot save favorites"
        return None

    def controls(self, left: Float32, y: Float32, rail: Float32, idle: Bool,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        h.rect(left-8,y-8,rail+16,66,14,chrome)
        var step = (rail+4)/Float32(COUNT+2)
        var compact = step < 80
        var any_saved = False
        for i in range(COUNT):
            var tool = self.tools[i]
            var occupied = tool != EMPTY
            any_saved = any_saved or occupied
            var title = String(i+1)
            if tool == UNAVAILABLE:
                title += " ?"
            elif not compact and occupied:
                title += (" Ink" if tool == INK else " Sketch" if tool == SKETCH else
                          " Taper" if tool == TAPER else " Angle" if tool == ANGLE else
                          " Tilt" if tool == TILT_PRESET else " Blob")
            var ready = self.mode == Mode.STORE_SLOT or (occupied if self.mode == Mode.CLEAR_SLOT else tool >= 0)
            h.button(Int32(FIRST+i),left+step*Float32(i),y,step-4,44,title,"",h.STYLE_TOOL,
                     panel if occupied else chrome,accent if occupied else paper,14)
            h.control_state(Int32(FIRST+i),idle and ready,False)
        for i in range(2):
            var key = Int32(STORE+i)
            var armed = self.mode == (Mode.STORE_SLOT if not i else Mode.CLEAR_SLOT)
            var title = String("Back" if armed else "Clear" if i else "Store")
            h.button(key,left+step*Float32(COUNT+i),y,step-4,44,title,"",h.STYLE_TOOL,
                     accent if armed else panel,chrome if armed else paper,14)
            h.control_state(key,idle and (not i or any_saved),armed)
