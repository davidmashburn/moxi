"""Device-local RGB swatches. One independent preference per slot."""
from moxi import app_host as h
from moxi import host_preferences as preferences
from moxi_vector.studio import RGB_MASK
from brush_favorites import COUNT as BRUSH_SLOTS

comptime SHOW = 682
comptime FIRST = SHOW+1
comptime COUNT = 12
comptime STORE = FIRST+COUNT
comptime CLEAR = STORE+1
comptime BACK = CLEAR+1
comptime MATCH = BACK+1
comptime VERSION = UInt8(1)
# Occupied slots always have their low byte set to 255.
comptime EMPTY = UInt32(0)
comptime DAMAGED = UInt32(1)
comptime UNAVAILABLE = UInt32(2)
# Brush favorites use 0..3. Stamps use the separate presets namespace.
comptime FIRST_KEY = 4


def key(slot: Int) raises -> Int:
    comptime assert BRUSH_SLOTS <= FIRST_KEY and FIRST_KEY+COUNT <= preferences.KEYS
    if not 0 <= slot < COUNT:
        raise Error("Invalid swatch")
    return FIRST_KEY+slot


def encode(color: UInt32) -> List[UInt8]:
    var data = List[UInt8](capacity=8)
    data.append(VERSION)
    for i in range(3):
        data.append(UInt8((color >> UInt32(24-8*i)) & 255))
    for i in range(4):
        data.append(~data[i])
    return data^


def decode(data: List[UInt8]) -> UInt32:
    if not len(data):
        return EMPTY
    if len(data) != 8 or data[0] != VERSION:
        return DAMAGED
    for i in range(4):
        if data[i+4] != ~data[i]:
            return DAMAGED
    return (UInt32(data[1]) << 24) | (UInt32(data[2]) << 16) | (UInt32(data[3]) << 8) | 255


def read_color(k: Int) raises -> UInt32:
    var data = preferences.inspect(k)
    return decode(data.value()) if data else DAMAGED


@fieldwise_init
struct Mode(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime PICK = Self(0)
    comptime SAVE = Self(1)
    comptime REMOVE = Self(2)


def caption(slot: Int, color: UInt32) -> String:
    if color == EMPTY:
        return String(slot+1)
    if color == DAMAGED or color == UNAVAILABLE:
        return String(slot+1," ?")
    return String("Swatch ",slot+1," · RGB ",color >> 24,", ",(color >> 16) & 255,", ",(color >> 8) & 255)


struct Swatches(Movable):
    var colors: List[UInt32]
    var mode: Mode
    var message: String

    def __init__(out self):
        self.colors = List[UInt32](capacity=COUNT)
        self.mode = Mode.PICK
        self.message = "Swatches · Pick or store a color"
        for i in range(COUNT):
            try:
                var color = read_color(key(i))
                self.colors.append(color)
                if color == DAMAGED:
                    self.message = "Unreadable swatch"
            except:
                self.colors.append(UNAVAILABLE)
                self.message = "Swatch storage unavailable"

    def can_match(self) -> Bool:
        var any_saved = False
        for color in self.colors:
            if color == DAMAGED or color == UNAVAILABLE:
                return False
            any_saved = any_saved or color != EMPTY
        return any_saved and self.mode == Mode.PICK

    def choices(mut self) -> List[UInt32]:
        var result = List[UInt32](capacity=COUNT)
        if not self.can_match():
            return result^
        # Read on the command, never while previewing the drawing. If the set
        # changed, refresh the grid and require a new tap before applying it.
        var current = Swatches()
        if current.colors != self.colors:
            self.message = "Swatch changed · Choose again"
            for i in range(COUNT):
                var color = current.colors[i]
                if color == UNAVAILABLE:
                    self.message = "Swatch storage unavailable"
                else:
                    self.colors[i] = color
                    if color == DAMAGED:
                        self.message = "Unreadable swatch"
            return result^
        for color in self.colors:
            if color != EMPTY:
                result.append(color)
        return result^

    def enabled(self, color: UInt32) -> Bool:
        if self.mode == Mode.SAVE:
            return color != UNAVAILABLE and color != DAMAGED
        if self.mode == Mode.REMOVE:
            return color != UNAVAILABLE and color != EMPTY
        return (color & 255) == 255

    def action(mut self, id: Int, current: UInt32) -> Optional[UInt32]:
        if id == STORE or id == CLEAR:
            var next = Mode.SAVE if id == STORE else Mode.REMOVE
            self.mode = Mode.PICK if self.mode == next else next
            self.message = ("Pick a swatch" if self.mode == Mode.PICK else
                            "Choose a slot to save or replace" if self.mode == Mode.SAVE else
                            "Choose a swatch to clear")
            return None
        var slot = id-FIRST
        if not 0 <= slot < COUNT or not self.enabled(self.colors[slot]):
            return None
        var mode = self.mode
        self.mode = Mode.PICK
        try:
            var k = key(slot)
            var stored = read_color(k)
            # Another window can edit favorites. Never recall or replace a
            # different color from the one the artist just tapped.
            if stored != self.colors[slot]:
                self.colors[slot] = stored
                self.message = "Swatch changed · Choose again"
            elif mode == Mode.SAVE:
                preferences.write(k,encode(current))
                self.colors[slot] = current | 255
                self.message = String("Saved swatch ",slot+1)
            elif mode == Mode.REMOVE:
                preferences.write(k,List[UInt8]())
                self.colors[slot] = EMPTY
                self.message = String("Cleared swatch ",slot+1)
            else:
                return (stored & RGB_MASK) | (current & 255)
        except:
            self.message = "Cannot read swatch" if mode == Mode.PICK else "Cannot save swatches"
        return None

    def controls(self, current: UInt32, x: Float32, bottom: Float32, rail: Float32,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32,
                 palette: Bool = False, pinned: Bool = False, unlocked: Bool = True):
        h.rect(x-8,bottom-104,rail+16,164,12,chrome)
        var step = (rail+4)/6
        var any_saved = False
        for i in range(COUNT):
            var color = self.colors[i]
            var left = x+Float32(i%6)*step+(step-48)/2
            var top = bottom-96+Float32(i//6)*52
            var saved = (color & 255) == 255
            any_saved = any_saved or saved or color == DAMAGED
            var chosen = saved and color == (current | 255)
            var id = Int32(FIRST+i)
            if saved:
                if chosen:
                    h.rect(left-2,top-2,48,48,18,accent)
                else:
                    h.rect(left-1,top-1,46,46,17,0x767F98FF)
            h.button(id,left,top,44,44,caption(i,color),"",Int32(h.STYLE_SWATCH if saved else h.STYLE_TOOL),
                     color if saved else panel,paper,Float32(16 if saved else 14))
            h.control_state(id,self.enabled(color) and (not pinned or self.mode != Mode.PICK),chosen)
        var y = bottom+8
        h.ellipse(x+2,y+2,40,40,paper)
        h.ellipse(x+5,y+5,34,34,current | 255)
        var match_width = min(Float32(110),rail/4) if palette else Float32(0)
        step = (rail-48+4-match_width)/3
        for i in range(3):
            var id = Int32(STORE+i)
            var saving = self.mode == Mode.SAVE
            var clearing = self.mode == Mode.REMOVE
            var selected = (i == 0 and saving) or (i == 1 and clearing)
            var label = "Store" if i == 0 else ("Clear" if i == 1 else "Back")
            h.button(id,x+48+Float32(i)*step,y,step-4,44,label,"",h.STYLE_TOOL,
                     accent if selected else panel,chrome if selected else paper,14)
            h.control_state(id,i != 1 or any_saved,selected)
        if palette:
            h.button(MATCH,x+rail+4-match_width,y,match_width-4,44,"Match all","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(MATCH,unlocked and self.can_match(),False)
