"""Six optional local path styles, loaded only while the library is open."""
from moxi import app_host as h
from moxi import host_preferences as preferences
from moxi_vector.appearance import SavedStyle
from moxi_vector.studio import PathPaint
from pen import finish_path
import style_wire
import swatches as sw

comptime SHOW = 723
comptime FIRST = SHOW+1
comptime COUNT = 6
comptime STORE = FIRST+COUNT
comptime CLEAR = STORE+1
comptime BACK = CLEAR+1
comptime FIRST_KEY = 16


@fieldwise_init
struct State(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime EMPTY = Self(0)
    comptime READY = Self(1)
    comptime DAMAGED = Self(2)
    comptime UNAVAILABLE = Self(3)


@fieldwise_init
struct Entry(ImplicitlyCopyable, Equatable):
    var state: State
    var style: Optional[SavedStyle]

    def caption(self, slot: Int) -> String:
        var kind = String("Empty")
        if self.state == State.READY:
            var p = self.style.value().paint
            if p.ramp.end:
                kind = "Radial" if p.ramp.radial else "Linear"
            else:
                kind = "Stroke" if not p.filled else ("Both" if p.outline else "Fill")
        elif self.state == State.DAMAGED:
            kind = "Damaged"
        elif self.state == State.UNAVAILABLE:
            kind = "Offline"
        return String(slot+1," · ",kind)


def key(slot: Int) raises -> Int:
    comptime assert FIRST_KEY >= sw.FIRST_KEY+sw.COUNT and FIRST_KEY+COUNT <= preferences.KEYS
    if not 0 <= slot < COUNT:
        raise Error("Invalid style slot")
    return FIRST_KEY+slot


def read_entry(slot: Int) -> Entry:
    try:
        var data = preferences.inspect(key(slot))
        if data:
            if not len(data.value()):
                return Entry(State.EMPTY,None)
            try:
                return Entry(State.READY,style_wire.decode(data.value()))
            except:
                pass
        return Entry(State.DAMAGED,None)
    except:
        return Entry(State.UNAVAILABLE,None)


def thumbnail(p: PathPaint, cx: Float32, cy: Float32):
    # Show the color progression on a common disc, irrespective of the
    # original page size, placement and gradient handle distances.
    h.ellipse(cx-20,cy-20,40,40,0xD9DFE9FF)
    h.path_begin()
    h.path_disc(cx,cy,15)
    var ramp = p.ramp
    if ramp.end:
        ramp.x = 0 if ramp.radial else -15
        ramp.y = 0
        ramp.u = 15
        ramp.v = 0
        ramp.sx = 0
        ramp.sy = 15 if ramp.radial else 0
    finish_path(cx,cy,1,p.color,min(Float64(7),max(Float64(1),p.width)),p.filled,p.outline,ramp)


struct Library(Movable):
    var entries: List[Entry]
    var current: SavedStyle
    var mode: sw.Mode
    var message: String

    def __init__(out self, current: SavedStyle):
        self.current = current
        self.entries = List[Entry](capacity=COUNT)
        self.message = "Saved styles"
        self.mode = sw.Mode.PICK
        for i in range(COUNT):
            var entry = read_entry(i)
            self.entries.append(entry)
            if entry.state == State.DAMAGED:
                self.message = "Clear damaged styles to reuse"
            elif entry.state == State.UNAVAILABLE:
                self.message = "Style storage unavailable"

    def enabled(self, state: State) -> Bool:
        if self.mode == sw.Mode.SAVE:
            return state == State.EMPTY or state == State.READY
        if self.mode == sw.Mode.REMOVE:
            return state == State.READY or state == State.DAMAGED
        return state == State.READY

    def action(mut self, id: Int) -> Optional[SavedStyle]:
        if id == STORE or id == CLEAR:
            var next = sw.Mode.SAVE if id == STORE else sw.Mode.REMOVE
            self.mode = sw.Mode.PICK if self.mode == next else next
            self.message = ("Pick a style" if self.mode == sw.Mode.PICK else
                            "Save or replace a style" if self.mode == sw.Mode.SAVE else
                            "Choose a style to clear")
            return None
        var slot = id-FIRST
        if not 0 <= slot < COUNT or not self.enabled(self.entries[slot].state):
            return None
        var mode = self.mode
        self.mode = sw.Mode.PICK
        var latest = read_entry(slot)
        if latest.state == State.UNAVAILABLE:
            self.message = "Cannot read style"
        elif self.entries[slot] != latest:
            self.entries[slot] = latest
            self.message = "Style changed · Choose again"
        elif mode == sw.Mode.PICK:
            return latest.style
        else:
            try:
                if mode == sw.Mode.SAVE:
                    preferences.write(key(slot),style_wire.encode(self.current))
                    self.entries[slot] = Entry(State.READY,self.current)
                    self.message = String("Saved style ",slot+1)
                else:
                    preferences.write(key(slot),List[UInt8]())
                    self.entries[slot] = Entry(State.EMPTY,None)
                    self.message = String("Cleared style ",slot+1)
            except:
                self.message = "Cannot save styles"
        return None

    def controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32):
        h.rect(x-8,bottom-152,rail+16,212,12,chrome)
        var cell = (rail+4)/2
        var clearable = False
        for i in range(COUNT):
            var left = x+Float32(i%2)*cell
            var top = bottom-144+50*Float32(i//2)
            var entry = self.entries[i]
            var id = Int32(FIRST+i)
            if entry.state == State.READY:
                thumbnail(entry.style.value().paint,left+22,top+22)
            clearable = clearable or entry.state == State.READY or entry.state == State.DAMAGED
            h.button(id,left+46,top,cell-50,44,entry.caption(i),"",h.STYLE_TOOL,panel,paper,14)
            h.control_state(id,self.enabled(entry.state),False)
        var step = (rail-44)/3
        thumbnail(self.current.paint,x+22,bottom+30)
        for i in range(3):
            var selected = (i == 0 and self.mode == sw.Mode.SAVE) or (i == 1 and self.mode == sw.Mode.REMOVE)
            var id = Int32(STORE+i)
            h.button(id,x+48+Float32(i)*step,bottom+8,step-4,44,
                     "Store" if i == 0 else ("Clear" if i == 1 else "Back"),"",h.STYLE_TOOL,
                     accent if selected else panel,chrome if selected else paper,14)
            h.control_state(id,i != 1 or clearable,selected)
