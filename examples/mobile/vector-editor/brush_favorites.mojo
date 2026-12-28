"""Device-local snapshots of brush settings. No drawing or history dependencies."""
from moxi import app_host as h
from moxi import host_preferences as preferences
from moxi_vector.archive import _put, _put_float, _unsigned, _float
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
comptime BYTES = 44
comptime COUNT = 4
comptime FIRST = 417
comptime STORE = FIRST+COUNT
comptime CLEAR = STORE+1
comptime EMPTY = -1
comptime UNAVAILABLE = -2


def supported(tool: Int) -> Bool:
    return INK <= tool <= ANGLE or tool == TILT_PRESET or tool == BLOB_PRESET


def checksum(data: List[UInt8]) -> UInt32:
    var value = UInt32(2166136261)
    for i in range(BYTES-4):
        value = (value ^ UInt32(data[i]))*16777619
    return value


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
                or not 5 <= r.roundness <= 100):
            raise Error("Invalid brush settings")

    def encode(self) raises -> List[UInt8]:
        self.validate()
        var data = List[UInt8](capacity=BYTES)
        data.append(STEADY_VERSION if self.response.steady else VERSION)
        data.append(UInt8(self.tool))
        data.append(UInt8(self.response.angle+90))
        data.append(UInt8(self.response.roundness))
        _put(data,UInt64(self.color),4)
        _put_float(data,self.diameter)
        _put_float(data,self.smooth)
        _put_float(data,self.response.minimum)
        _put_float(data,self.response.speed)
        _put(data,UInt64(checksum(data)),4)
        return data^

    @staticmethod
    def decode(data: List[UInt8]) raises -> Self:
        if len(data) != BYTES or (data[0] != VERSION and data[0] != STEADY_VERSION) or UInt64(checksum(data)) != _unsigned(data,BYTES-4,4):
            raise Error("Unreadable brush")
        var r = Response()
        r.steady = data[0] == STEADY_VERSION
        r.angle = Int(data[2])-90
        r.roundness = Int(data[3])
        r.minimum = _float(data,24)
        r.speed = _float(data,32)
        var item = Self(Int(data[1]),UInt32(_unsigned(data,4,4)),_float(data,8),_float(data,16),r)
        item.validate()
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
