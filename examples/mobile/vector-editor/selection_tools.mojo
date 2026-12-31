"""Page-space selection slots, independent of the active pixel layer."""
from std.math import ceil
from moxi import tool_icons as icons
from moxi import app_host as h
from moxi.pixel_channel import ChannelRef
import moxi.pixel_marquee as modes
import moxi.pixel_morphology as morph
from moxi_vector.saved_selections import SavedSelections, SELECTION_SLOTS
from moxi_vector.studio import Studio
from pixel_wire import SelectionChange
from recovery import Recovery


comptime QUICK_MASK = 1230
comptime CANCEL_QUICK = QUICK_MASK+1
comptime NEXT = 1022
comptime SAVE = NEXT+1
comptime RECALL = SAVE+1
comptime MODE = RECALL+1
comptime CLEAR = MODE+1
comptime ROW = 50
comptime STEPS = 32


struct SelectionJob(Movable):
    """Freeze the marquee before admission. Never start a pixel stroke."""
    var slot: Int
    var revision: UInt64
    var snapshot: Optional[morph.SelectionFilter]
    var writer: Optional[SelectionChange]

    def __init__(out self, book: Studio, slot: Int, region: modes.PixelMarquee,
                 width: Float32, height: Float32, clear: Bool) raises:
        self.slot = slot
        self.revision = book.revision
        self.snapshot = None
        self.writer = None
        if clear:
            self.writer = SelectionChange(book,slot,ChannelRef())
        else:
            self.snapshot = morph.SelectionFilter(region,Int(ceil(width)),Int(ceil(height)),morph.SNAPSHOT,0)

    def advance(mut self, mut book: Studio, mut journal: Recovery, tiles: Int) raises -> Bool:
        if self.revision != book.revision:
            raise Error("Selection document changed")
        if self.snapshot:
            if not self.snapshot.value().advance(STEPS):
                return False
            var frozen = self.snapshot.take().finish()
            self.writer = SelectionChange(book,self.slot,frozen.channel)
        if not self.writer.value().advance(tiles):
            return False
        var edit = self.writer.take()
        if journal.admit(len(edit.data)):
            var record = edit^.publish(book)
            journal.write(record^)
        return True


struct SelectionSlots(ImplicitlyCopyable):
    var slot: Int
    var mode: Int

    def __init__(out self):
        self.slot = 0
        self.mode = modes.REPLACE

    def reset_mode(mut self):
        self.mode = modes.REPLACE

    def cycle(mut self, id: Int32):
        if id == NEXT:
            self.slot = (self.slot+1)%SELECTION_SLOTS
        self.mode = (self.mode+1)%(modes.INTERSECT+1) if id == MODE else modes.REPLACE

    def recall(mut self, saved: SavedSelections, region: modes.PixelMarquee) raises -> modes.PixelMarquee:
        var result = region.combined(saved.recall(self.slot),self.mode)
        self.mode = modes.REPLACE
        return result

    def controls(self, saved: SavedSelections, selection: Bool, idle: Bool, writable: Bool,
                 left: Float32, y: Float32, rail: Float32, panel: UInt32, paper: UInt32,
                 accent: UInt32, chrome: UInt32):
        var occupied = saved.occupied(self.slot)
        var wide = rail >= 502
        var quick = Float32(100 if wide else 48)
        var first = (rail-quick)*Float32(0.25)
        var cell = (rail-quick+4-first)/4
        h.button(QUICK_MASK,left+rail-quick+4,y,quick-4,44,"Quick Mask","" if wide else icons.BRUSH,
                 h.STYLE_TOOL,panel,paper,14)
        h.control_state(QUICK_MASK,idle and writable,False)
        var x = left+first
        var name = String("Selection " if wide else "Slot ",self.slot+1,"/",SELECTION_SLOTS)
        h.button(NEXT,left,y,first-4,44,name,"",h.STYLE_TOOL,panel,accent if occupied else paper,14)
        h.control_state(NEXT,idle,False)
        h.button(SAVE,x,y,cell-4,44,"Overwrite" if occupied and wide else "Update" if occupied else
                 "Save selection" if wide and rail >= 640 else "Save","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(SAVE,idle and writable and selection,False)
        h.button(RECALL,x+cell,y,cell-4,44,"Recall","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(RECALL,idle and occupied,False)
        var mode = self.mode if selection else modes.REPLACE
        var label = ("Add" if mode == modes.ADD else "Subtract" if mode == modes.SUBTRACT else
                     "Intersect" if mode == modes.INTERSECT else "Set")
        var mixed = mode != modes.REPLACE
        h.button(MODE,x+2*cell,y,cell-4,44,label,"",h.STYLE_TOOL,
                 accent if mixed else panel,chrome if mixed else paper,14)
        h.control_state(MODE,idle and occupied and selection,mixed)
        h.button(CLEAR,x+3*cell,y,cell-4,44,"Clear slot" if wide else "Clear","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(CLEAR,idle and writable and occupied,False)
