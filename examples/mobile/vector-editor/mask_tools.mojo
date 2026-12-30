"""Layer mask controls and interruptible conversion from a page selection."""
from moxi import app_host as h
from moxi.pixel_channel import ChannelRef, PixelChannel
from moxi.pixel_mask import LayerMask
from moxi.pixel_marquee import PixelMarquee
import moxi.pixel_morphology as morph
from moxi_vector.studio import Studio, ApplyMask
from recovery import Recovery
from pixel_wire import MaskChange, apply_mask


comptime FROM_SELECTION = 1010
comptime WHITE = FROM_SELECTION+1
comptime BLACK = WHITE+1
comptime TOGGLE = BLACK+1
comptime DISCARD = TOGGLE+1
comptime APPLY = DISCARD+1
comptime INVERT = APPLY+1
comptime SELECT = INVERT+1
comptime ROW = 50
comptime SINGLE_ROW = 610
comptime STEPS = 32


struct MaskJob(Movable):
    var transfer: Optional[ApplyMask]
    var snapshot: Optional[morph.SelectionFilter]
    var change: Optional[MaskChange]

    def __init__(out self, book: Studio, action: Int32, region: PixelMarquee) raises:
        ref layer = book.layers[book.pixel_target]
        ref plane = book.planes[layer.plane]
        self.transfer = None
        self.snapshot = None
        self.change = None
        if action == APPLY:
            self.transfer = ApplyMask(book,book.pixel_target)
            return
        if action == FROM_SELECTION:
            self.snapshot = morph.SelectionFilter(region.local(layer.origin.x,layer.origin.y),
                                                   plane.width,plane.height,morph.SNAPSHOT,0)
            return
        var result = LayerMask()
        if action == TOGGLE and plane.mask.present():
            result = LayerMask(plane.mask.channel,not plane.mask.enabled)
        elif action == INVERT and plane.mask.present():
            result = plane.mask.inverted()
        elif (action == WHITE or action == BLACK) and not plane.mask.present():
            result = LayerMask(ChannelRef(PixelChannel(plane.width,plane.height,action == WHITE)))
        elif action != DISCARD:
            raise Error("Invalid layer mask action")
        self.change = MaskChange(book,book.pixel_target,result)

    def advance(mut self, mut book: Studio, mut journal: Recovery, tiles: Int) raises -> Bool:
        if self.transfer:
            if not self.transfer.value().advance(book,tiles):
                return False
            var apply = apply_mask(book.pixel_target)
            book.cancel_pixels()
            if journal.admit(len(apply)):
                self.transfer.take().publish(book)
                journal.write(apply^)
            return True
        if self.snapshot:
            if not self.snapshot.value().advance(STEPS):
                return False
            var snapshot = self.snapshot.take()
            var local = snapshot^.finish()
            self.change = MaskChange(book,book.pixel_target,LayerMask(local.channel))
        if not self.change.value().advance(tiles):
            return False
        var edit = self.change.take()
        book.cancel_pixels()
        if journal.admit(len(edit.data)):
            var record = edit^.publish(book)
            journal.write(record^)
        return True


def height(mask: LayerMask, rail: Float32) -> Float32:
    return Float32(2*ROW if mask.present() and rail < SINGLE_ROW else ROW)


def controls(mask: LayerMask, selection: Bool, idle: Bool, editable: Bool, alpha_locked: Bool, left: Float32,
             y: Float32, rail: Float32, panel: UInt32, paper: UInt32, accent: UInt32, chrome: UInt32):
    var present = mask.present()
    var wide = rail >= 502
    var split = present and rail < SINGLE_ROW
    var caption = Float32(92 if wide else 54)
    var cell = (rail-caption+4)/Float32(6 if present and not split else 3)
    var label = "Layer mask" if wide else "Mask"
    h.text(5,left,y,caption,44,label,14,weight=h.WEIGHT_BOLD,color=accent if mask.enabled else paper)
    var x = left+caption
    h.button(FROM_SELECTION,x,y,cell-4,44,"Replace" if present else "From selection" if wide else "Selection",
             "",h.STYLE_TOOL,panel,paper,14)
    h.control_state(FROM_SELECTION,editable and selection,False)
    if not present:
        h.button(WHITE,x+cell,y,cell-4,44,"White","",h.STYLE_TOOL,panel,paper,14)
        h.button(BLACK,x+2*cell,y,cell-4,44,"Black","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(WHITE,editable,False)
        h.control_state(BLACK,editable,False)
        return
    h.button(SELECT,x+cell,y,cell-4,44,"To selection" if wide else "Select","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(SELECT,idle,False)
    h.button(INVERT,x+2*cell,y,cell-4,44,"Invert","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(INVERT,editable,False)
    var start = x if split else x+3*cell
    var row = y+ROW if split else y
    h.button(TOGGLE,start,row,cell-4,44,"Disable" if mask.enabled else "Enable","",h.STYLE_TOOL,
             accent if mask.enabled else panel,chrome if mask.enabled else paper,14)
    h.control_state(TOGGLE,editable,False)
    h.button(APPLY,start+cell,row,cell-4,44,"Apply","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(APPLY,editable and mask.enabled and not alpha_locked,False)
    h.button(DISCARD,start+2*cell,row,cell-4,44,"Discard","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(DISCARD,editable,False)
