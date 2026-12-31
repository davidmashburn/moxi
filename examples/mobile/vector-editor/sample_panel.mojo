"""Sample source color into the current brush or a pending paint edit."""
import style_panel as styles
import swatches as sw
from moxi import app_host as h
from moxi_vector.hit_probe import HitProbe
from moxi_vector.studio import Studio, RGB_MASK

comptime SHOW = 293
comptime RGB = 294
comptime RGBA = 295
comptime CANCEL = 296
comptime STYLE = 601


struct Sampler(Movable):
    var saved: Optional[styles.Library]
    var library: Optional[sw.Swatches]
    var probe: Optional[HitProbe]
    var mode: Int
    var allow_style: Bool
    var source: Int
    var incompatible: Bool
    var missed: Bool

    def __init__(out self, allow_style: Bool = False):
        self.probe = None
        self.saved = None
        self.library = None
        self.mode = RGB
        self.allow_style = allow_style
        self.source = -1
        self.incompatible = False
        self.missed = False

    def choose(mut self, id: Int):
        if not self.probe and (id == RGB or id == RGBA or (id == STYLE and self.allow_style)):
            self.mode = id
            self.incompatible = False

    def begin(mut self, book: Studio, x: Float64, y: Float64):
        self.source = -1
        self.incompatible = False
        try:
            self.probe = HitProbe(book,x,y)
            self.missed = False
        except:
            self.probe = None
            self.missed = True

    def advance(mut self, book: Studio, current: UInt32) -> Optional[UInt32]:
        if not self.probe:
            return None
        try:
            if not self.probe.value().advance_frame(book):
                return None
            var color = self.probe.value().color
            var slot = self.probe.value().slot
            self.probe = None
            if slot >= 0:
                self.source = slot
                return color if self.mode == RGBA else (color & RGB_MASK) | (current & 255)
        except:
            self.probe = None
        self.missed = True
        return None

    def title(self) -> String:
        if self.saved:
            return self.saved.value().message.copy()
        if self.library:
            return self.library.value().message.copy()
        if self.probe:
            return String("Sampling…")
        if self.incompatible:
            return String("Style needs a compatible path")
        if self.missed:
            return String("No paint here · Tap again")
        if self.mode == STYLE:
            return String("Tap a path to copy its style")
        return String("Tap artwork to sample")

    def controls(self, current: UInt32, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32):
        if self.saved:
            self.saved.value().controls(x,bottom,rail,chrome,panel,paper,accent)
            return
        if self.library:
            self.library.value().controls(current,x,bottom,rail,chrome,panel,paper,accent)
            return
        if self.mode == STYLE:
            var width = min(rail,Float32(164))
            h.button(styles.SHOW,x+rail-width,bottom-44,width,44,"Saved styles","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(styles.SHOW,not self.probe,False)
        var modes = 3 if self.allow_style else 2
        var step = (rail+4)/Float32(modes+2)
        for i in range(modes):
            var id = Int32(STYLE if i == 2 else RGB+i)
            var chosen = self.mode == Int(id)
            var label = "RGB" if i == 0 else (("With alpha" if step >= 86 else "Alpha") if i == 1 else "Style")
            h.button(id,x+Float32(i)*step,bottom+8,step-4,44,label,"",
                     h.STYLE_TOOL,accent if chosen else panel,chrome if chosen else paper,14)
            h.control_state(id,not self.probe,chosen)
        h.button(sw.SHOW,x+Float32(modes)*step,bottom+8,step-4,44,
                 "Swatches" if step >= 78 else "Colors","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(sw.SHOW,not self.probe,False)
        h.button(CANCEL,x+Float32(modes+1)*step,bottom+8,step-4,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
