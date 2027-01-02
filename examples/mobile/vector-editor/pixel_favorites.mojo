"""Device-local pixel brush presets. Inspect slots only on open or explicit use."""
from moxi import app_host as h
from moxi import host_preferences as preferences
from pixel_preset import PixelPreset
import profile_panel as profiles
from style_panel import State
from swatches import Mode

comptime SHOW = 1485
comptime FIRST = SHOW+1
comptime COUNT = 6
comptime STORE = FIRST+COUNT
comptime CLEAR = STORE+1
comptime BACK = CLEAR+1
comptime FIRST_KEY = 26
comptime HEIGHT = 252
comptime TITLE = "Brush presets · Keep color and texture"


def key(slot: Int) raises -> Int:
    comptime assert FIRST_KEY >= profiles.FIRST_KEY+profiles.COUNT and FIRST_KEY+COUNT <= preferences.KEYS
    if not 0 <= slot < COUNT:
        raise Error("Invalid pixel brush slot")
    return FIRST_KEY+slot


def enabled(mode: Mode, state: State) -> Bool:
    if mode == Mode.SAVE:
        return state == State.EMPTY or state == State.READY
    if mode == Mode.REMOVE:
        return state == State.READY or state == State.DAMAGED
    return state == State.READY


@fieldwise_init
struct Entry(Movable):
    var state: State
    var data: List[UInt8]
    var brush: Optional[PixelPreset]

    @staticmethod
    def from_bytes(var data: List[UInt8]) -> Self:
        if not len(data):
            return Self(State.EMPTY,data^,None)
        try:
            var brush = PixelPreset.decode(data)
            return Self(State.READY,data^,brush)
        except:
            return Self(State.DAMAGED,data^,None)

    def caption(self, slot: Int) -> String:
        if self.brush:
            var brush = self.brush.value()
            return String(slot+1," · ","Pencil " if brush.pencil else "Brush ",brush.diameter," px")
        return String(slot+1," · ","Empty" if self.state == State.EMPTY else
                      "Offline" if self.state == State.UNAVAILABLE else "Damaged")


def read_entry(slot: Int) -> Entry:
    try:
        var raw = preferences.inspect(key(slot))
        if raw:
            return Entry.from_bytes(raw.take())
        return Entry(State.DAMAGED,List[UInt8](),None)
    except:
        return Entry(State.UNAVAILABLE,List[UInt8](),None)


struct Library(Movable):
    var entries: List[Entry]
    var mode: Mode
    var message: String

    def __init__(out self):
        self.mode = Mode.PICK
        self.message = TITLE
        self.entries = List[Entry](capacity=COUNT)
        for i in range(COUNT):
            self.entries.append(read_entry(i))

    def disarm(mut self):
        # A viewport resize cancels input but should keep the panel open.
        if self.mode != Mode.PICK:
            self.mode = Mode.PICK
            self.message = TITLE

    def action(mut self, id: Int, current: PixelPreset) -> Optional[PixelPreset]:
        if id == STORE or id == CLEAR:
            var choice = Mode.SAVE if id == STORE else Mode.REMOVE
            self.mode = Mode.PICK if self.mode == choice else choice
            self.message = (TITLE if self.mode == Mode.PICK else
                            "Save or replace a brush" if self.mode == Mode.SAVE else
                            "Choose a brush to clear")
            return None
        var slot = id-FIRST
        if not 0 <= slot < COUNT or not enabled(self.mode,self.entries[slot].state):
            return None
        var mode = self.mode
        self.mode = Mode.PICK
        var latest = read_entry(slot)
        if latest.state == State.UNAVAILABLE:
            self.message = "Cannot read brush"
            self.entries[slot] = latest^
        elif latest.state != self.entries[slot].state or latest.data != self.entries[slot].data:
            self.message = "Brush changed · Try again"
            self.entries[slot] = latest^
        elif mode == Mode.PICK:
            return latest.brush
        else:
            try:
                var data = List[UInt8]()
                if mode == Mode.SAVE:
                    data = current.encode()
                preferences.write(key(slot),data)
                self.entries[slot] = Entry.from_bytes(data^)
                self.message = String("Saved brush " if mode == Mode.SAVE else "Cleared brush ",slot+1)
            except:
                self.message = "Cannot save brushes"
        return None

    def controls(self, left: Float32, bottom: Float32, rail: Float32, done: Int32,
                 idle: Bool, chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        h.text(5,left,bottom-244,rail,44,self.message.copy(),14,align=h.ALIGN_CENTER,color=paper)
        var cell = (rail+4)/2
        var writable = False
        var clearable = False
        for i in range(COUNT):
            ref entry = self.entries[i]
            var id = Int32(FIRST+i)
            var y = bottom-194+50*Float32(i//2)
            writable = writable or enabled(Mode.SAVE,entry.state)
            clearable = clearable or enabled(Mode.REMOVE,entry.state)
            h.button(id,left+Float32(i%2)*cell,y,cell-4,44,entry.caption(i),"",h.STYLE_TOOL,panel,paper,14)
            h.control_state(id,idle and enabled(self.mode,entry.state),False)
        var step = (rail+4)/4
        for i in range(4):
            var id = Int32(STORE+i) if i < 3 else done
            var selected = (i == 0 and self.mode == Mode.SAVE) or (i == 1 and self.mode == Mode.REMOVE)
            var label = String("Store" if i == 0 else "Clear" if i == 1 else "Back" if i == 2 else "Done")
            h.button(id,left+Float32(i)*step,bottom-44,step-4,44,label^,"",h.STYLE_TOOL,
                     accent if selected else panel,chrome if selected else paper,14)
            h.control_state(id,idle and (writable if i == 0 else clearable if i == 1 else True),selected)
