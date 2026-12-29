"""Four optional device-local pressure envelopes. No reads while drawing."""
from moxi import app_host as h
from moxi import host_preferences as preferences
from moxi_vector.ink import InkVertex
from moxi_vector.widths import WidthStamp
import profile_wire
import style_panel as styles
from style_panel import State
from swatches import Mode

comptime SHOW = 794
comptime FIRST = SHOW+1
comptime COUNT = 4
comptime STORE = FIRST+COUNT
comptime CLEAR = STORE+1
comptime BACK = CLEAR+1
comptime FIRST_KEY = 22


def key(slot: Int) raises -> Int:
    comptime assert FIRST_KEY >= styles.FIRST_KEY+styles.COUNT and FIRST_KEY+COUNT <= preferences.KEYS
    if not 0 <= slot < COUNT:
        raise Error("Invalid profile slot")
    return FIRST_KEY+slot


@fieldwise_init
struct Entry(Movable):
    var state: State
    var data: List[UInt8]
    var stamp: WidthStamp

    def caption(self, slot: Int) -> String:
        var label = "Empty" if self.state == State.EMPTY else "Saved"
        if self.state == State.DAMAGED:
            label = "Damaged"
        elif self.state == State.UNAVAILABLE:
            label = "Offline"
        return String(slot+1," · ",label)

    def thumbnail(self, x: Float32, y: Float32, w: Float32, color: UInt32):
        if self.state != State.READY:
            return
        ref stamp = self.stamp
        var n = len(stamp.positions)
        h.path_begin()
        for i in range(2*n):
            var j = i if i < n else 2*n-i-1
            var u = x+Float32(stamp.positions[j])*w
            var v = y+Float32(stamp.levels[j])*Float32(-15 if i < n else 15)
            if not i:
                h.path_move(u,v)
            else:
                h.path_line(u,v)
        h.path_close()
        h.path_paint_rgba(color)


def read_entry(slot: Int) -> Entry:
    try:
        var raw = preferences.inspect(key(slot))
        if raw:
            var data = raw.take()
            if not len(data):
                return Entry(State.EMPTY,data^,WidthStamp())
            try:
                var stamp = profile_wire.decode(data)
                return Entry(State.READY,data^,stamp^)
            except:
                return Entry(State.DAMAGED,data^,WidthStamp())
        return Entry(State.DAMAGED,List[UInt8](),WidthStamp())
    except:
        return Entry(State.UNAVAILABLE,List[UInt8](),WidthStamp())


struct Library(Movable):
    var entries: List[Entry]
    var mode: Mode
    var message: String

    def __init__(out self):
        self.entries = List[Entry](capacity=COUNT)
        self.mode = Mode.PICK
        self.message = "Width profiles"
        for i in range(COUNT):
            self.entries.append(read_entry(i))

    def enabled(self, state: State) -> Bool:
        if self.mode == Mode.SAVE:
            return state == State.EMPTY or state == State.READY
        if self.mode == Mode.REMOVE:
            return state == State.READY or state == State.DAMAGED
        return state == State.READY

    def action(mut self, id: Int, preview: List[InkVertex]) -> Optional[WidthStamp]:
        if id == STORE or id == CLEAR:
            var choice = Mode.SAVE if id == STORE else Mode.REMOVE
            self.mode = Mode.PICK if self.mode == choice else choice
            self.message = ("Width profiles" if self.mode == Mode.PICK else
                            "Save or replace a profile" if self.mode == Mode.SAVE else
                            "Choose a profile to clear")
            return None
        var slot = id-FIRST
        if not 0 <= slot < COUNT or not self.enabled(self.entries[slot].state):
            return None
        var mode = self.mode
        self.mode = Mode.PICK
        var latest = read_entry(slot)
        if latest.state == State.UNAVAILABLE:
            self.message = "Cannot read profile"
        elif latest.state != self.entries[slot].state or latest.data != self.entries[slot].data:
            self.entries[slot] = latest^
            self.message = "Profile changed · Try again"
        elif mode == Mode.PICK:
            var result = WidthStamp()
            swap(result,latest.stamp)
            return result^
        else:
            var replacement = Entry(State.EMPTY,List[UInt8](),WidthStamp())
            if mode == Mode.SAVE:
                try:
                    var current = WidthStamp()
                    current.capture(preview)
                    var data = profile_wire.encode(current)
                    var stamp = profile_wire.decode(data)
                    replacement = Entry(State.READY,data^,stamp^)
                except:
                    self.message = "Too detailed · Use Copy width"
                    return None
            try:
                preferences.write(key(slot),replacement.data)
                self.entries[slot] = replacement^
                self.message = String("Saved profile " if mode == Mode.SAVE else "Cleared profile ",slot+1)
            except:
                self.message = "Cannot save profiles"
        return None

    def controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32):
        h.rect(x-8,bottom-102,rail+16,162,12,chrome)
        var cell = (rail+4)/2
        var thumb = min(Float32(108),cell-105)
        var clearable = False
        for i in range(COUNT):
            ref entry = self.entries[i]
            var left = x+Float32(i%2)*cell
            var top = bottom-94+50*Float32(i//2)
            var id = Int32(FIRST+i)
            entry.thumbnail(left+3,top+22,thumb-8,paper)
            clearable = clearable or entry.state == State.READY or entry.state == State.DAMAGED
            h.button(id,left+thumb,top,cell-thumb-4,44,entry.caption(i),"",h.STYLE_TOOL,panel,paper,13)
            h.control_state(id,self.enabled(entry.state),False)
        var step = (rail+4)/3
        for i in range(3):
            var selected = (i == 0 and self.mode == Mode.SAVE) or (i == 1 and self.mode == Mode.REMOVE)
            var id = Int32(STORE+i)
            h.button(id,x+Float32(i)*step,bottom+8,step-4,44,
                     "Store" if i == 0 else ("Clear" if i == 1 else "Back"),"",h.STYLE_TOOL,
                     accent if selected else panel,chrome if selected else paper,14)
            h.control_state(id,i != 1 or clearable,selected)
