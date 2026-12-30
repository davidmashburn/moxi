"""Assign several source colors in one reversible edit."""
import swatches as sw
from moxi import app_host as h
from moxi_vector.color_limit import ColorLimit, can_limit, match_colors
from moxi_vector.harmony import Harmony
from moxi_vector.visibility import paint_position
from moxi_vector.palette import Palette, RGB_BITS
from moxi_vector.studio import Studio

comptime SHOW = 335
comptime PREVIOUS = 336
comptime NEXT = 337
comptime COLOR = 338
comptime PIN = 339
comptime ROTATE = 340
comptime RESET = 341
comptime COMPARE = 342
comptime CANCEL = 343
comptime APPLY = 344
comptime ADJUST = 595
comptime HUE = 596
comptime SATURATION = 597
comptime LIGHTNESS = 598
comptime SCOPE = 599
comptime BACK = 600
comptime EXTRAS = 652
comptime LIMIT = 653
comptime QUANTITY = 654
comptime FEWER = 655
comptime MORE = 656
comptime SHORT_SPAN = 16


struct PalettePanel(Movable):
    var mapping: Palette
    var index: Int
    var original: Bool
    var harmony: Optional[Harmony]
    var library: Optional[sw.Swatches]
    var reduction: Optional[ColorLimit]
    var single: Bool
    var first: Int
    var stop: Int

    def __init__(out self, book: Studio, slots: List[Int], isolate: Bool) raises:
        self.mapping = Palette(book.current_layer,book.revision,len(book.marks),slots)
        self.index = 0
        self.original = False

        self.library = None
        self.reduction = None
        self.harmony = None
        self.single = False
        self.first = -1
        self.stop = -1
        if isolate and len(slots) <= SHORT_SPAN:
            # Restacking moves marks between sorted slots. Endpoints suffice.
            ref order = book.layers[book.current_layer].slots
            var start = paint_position(order,slots[0])
            var end = paint_position(order,slots[len(slots)-1])+1
            if start >= 0 and 0 < end-start <= SHORT_SPAN:
                self.first = start
                self.stop = end

    def title(self) -> String:
        if self.library:
            return self.library.value().message.copy()
        if not self.mapping.ready():
            return String("Reading colors…")
        if self.reduction:
            ref limit = self.reduction.value()
            return String("Limit · ",limit.count," of ",len(limit.colors)," colors")
        if self.harmony:
            if self.single:
                return String("Adjust color ",self.index+1)
            return String("Adjust · ",self.mapping.unlocked()," unlocked")
        return String("All paints · " if self.mapping.extended() else "Palette · ",self.index+1,"/",len(self.mapping.rows),
                      " · ×",self.mapping.rows[self.index].count)

    def action(mut self, id: Int, x: Float32) -> Bool:
        if self.library:
            if id == sw.BACK:
                self.library = None
                return False
            var row = self.mapping.rows[self.index]
            if id == sw.MATCH:
                if not self.mapping.unlocked():
                    return False
                var colors = self.library.value().choices()
                if not len(colors):
                    return False
                _ = match_colors(self.mapping,colors)
            else:
                if row.pinned and self.library.value().mode == sw.Mode.PICK and sw.FIRST <= id < sw.STORE:
                    return False
                var picked = self.library.value().action(id,row.target | 255)
                if not picked or row.pinned:
                    return False
                self.mapping.rows[self.index].target = picked.value() & RGB_BITS
            self.original = False
            self.library = None
            return True
        if id == COMPARE:
            self.original = not self.original
            return True
        if self.reduction:
            if id == BACK:
                self.reduction = None
                return False
            ref limit = self.reduction.value()
            var count = limit.count
            if id == FEWER or id == MORE:
                count += -1 if id == FEWER else 1
            elif id == QUANTITY and x >= 0 and x <= 1:
                count = limit.minimum+Int(x*Float32(len(limit.colors)-limit.minimum)+0.5)
            elif id == RESET:
                count = len(limit.colors)
            else:
                return False
            limit.update(self.mapping,count)
            self.original = False
            return True
        if self.harmony:
            if id == BACK:
                self.harmony = None
                return False
            ref change = self.harmony.value()
            if id == SCOPE and not self.mapping.rows[self.index].pinned and self.mapping.unlocked() > 1:
                self.single = not self.single
            elif id == RESET:
                change.hue = 0
                change.saturation = 0
                change.lightness = 0
            elif HUE <= id <= LIGHTNESS and x >= 0 and x <= 1:
                if id == HUE:
                    change.hue = Int(x*360+0.5)-180
                elif id == SATURATION:
                    change.saturation = Int(x*200+0.5)-100
                else:
                    change.lightness = Int(x*200+0.5)-100
            else:
                return False
            change.update(self.mapping,self.index if self.single else -1)
            self.original = False
            return True
        if id == sw.SHOW:
            self.library = sw.Swatches()
            if self.mapping.rows[self.index].pinned and self.library.value().can_match():
                self.library.value().message = "Pinned · Store or match other colors"
            return False
        if id == LIMIT and can_limit(self.mapping):
            var limit = ColorLimit(self.mapping)
            limit.update(self.mapping,len(limit.colors)-1)
            self.reduction = limit^
            self.original = False
            return True
        if id == ADJUST and self.mapping.unlocked():
            self.harmony = Harmony(self.mapping)
            self.single = False
            return False
        if id == EXTRAS:
            self.mapping.switch_paints()
            self.original = False
            self.index = min(self.index,len(self.mapping.rows)-1)
            return True
        var n = len(self.mapping.rows)
        if id == PREVIOUS or id == NEXT:
            self.index = (self.index+n+(1 if id == NEXT else -1))%n
            return False
        if id == PIN:
            self.mapping.rows[self.index].pinned = not self.mapping.rows[self.index].pinned
            return False
        if id == COLOR and not self.mapping.rows[self.index].pinned and x >= 0 and x <= 16777215:
            self.mapping.rows[self.index].target = UInt32(x) << 8
        elif id == ROTATE:
            self.mapping.rotate()
        elif id == RESET:
            self.mapping.reset()
        else:
            return False
        self.original = False
        return True

    def controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32, writable: Bool):
        if not self.mapping.ready():
            h.button(CANCEL,x,bottom+8,rail,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
            return
        if self.library:
            var row = self.mapping.rows[self.index]
            self.library.value().controls(row.target | 255,x,bottom,rail,chrome,panel,paper,accent,
                                          True,row.pinned,self.mapping.unlocked() > 0)
            return
        if self.reduction:
            self.limits(x,bottom,rail,chrome,panel,paper,accent)
        elif self.harmony:
            self.adjustments(x,bottom,rail,chrome,panel,paper,accent)
        else:
            self.assignments(x,bottom,rail,chrome,panel,paper,accent)
        var step = (rail+4)/3
        h.button(CANCEL,x,bottom+8,step-4,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
        h.button(COMPARE,x+step,bottom+8,step-4,44,"Preview" if self.original else "Original","",
                 h.STYLE_TOOL,panel,paper,14)
        h.button(APPLY,x+2*step,bottom+8,step-4,44,"Apply","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(APPLY,writable and self.mapping.changed(),False)

    def limits(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
               panel: UInt32, paper: UInt32, accent: UInt32):
        ref limit = self.reduction.value()
        var y = bottom-98
        h.rect(x-8,y-42,rail+16,196,12,chrome)
        var swatch = rail/Float32(limit.count)
        for i in range(limit.count):
            h.rect(x+Float32(i)*swatch,y-34,swatch-1,24,3,limit.colors[i] | 255)
        var width = len(limit.colors)-limit.minimum
        var fraction = Float32(limit.count-limit.minimum)/Float32(width)
        h.text(8,x,y,110,44,String("Colors ",limit.count),14,color=paper)
        h.slider(QUANTITY,x+96,y,rail-96,44,"Color count",fraction,accent,panel)
        var step = (rail+4)/4
        h.button(BACK,x,y+52,step-4,44,"Back","",h.STYLE_TOOL,panel,paper,14)
        h.button(FEWER,x+step,y+52,step-4,44,"Fewer","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(FEWER,limit.count>limit.minimum,False)
        h.button(MORE,x+2*step,y+52,step-4,44,"More","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(MORE,limit.count<len(limit.colors),False)
        h.button(RESET,x+3*step,y+52,step-4,44,"Reset","",h.STYLE_TOOL,panel,paper,14)

    def adjustments(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                    panel: UInt32, paper: UInt32, accent: UInt32):
        ref change = self.harmony.value()
        var y = bottom-202
        h.rect(x-8,y-24,rail+16,282,12,chrome)
        var swatch = rail/Float32(len(self.mapping.rows))
        for i in range(len(self.mapping.rows)):
            var left = x+Float32(i)*swatch
            var color = self.mapping.rows[i].target
            h.rect(left,y-18,swatch-1,12,2,color | 255)
            if self.single and self.index == i:
                h.rect(left,y-4,swatch-1,2,1,paper)
        for i in range(3):
            var name = String("Hue" if not i else ("Saturation" if i == 1 else "Lightness"))
            var value = change.hue if not i else (change.saturation if i == 1 else change.lightness)
            var limit = 180 if not i else 100
            h.text(8,x,y,126,44,String(name," ",value,"%" if i else "°"),14,color=paper)
            h.slider(Int32(HUE+i),x+122,y,rail-122,44,name,Float32(value+limit)/Float32(limit*2),accent,panel)
            y += 52
        var step = (rail+4)/3
        h.button(BACK,x,y,step-4,44,"Back","",h.STYLE_TOOL,panel,paper,14)
        h.button(SCOPE,x+step,y,step-4,44,"One color" if self.single else "All colors","",h.STYLE_TOOL,
                 accent if self.single else panel,chrome if self.single else paper,14)
        h.control_state(SCOPE,not self.mapping.rows[self.index].pinned and self.mapping.unlocked()>1,self.single)
        h.button(RESET,x+2*step,y,step-4,44,"Reset","",h.STYLE_TOOL,panel,paper,14)

    def assignments(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                    panel: UInt32, paper: UInt32, accent: UInt32):
        var y = bottom-98
        h.rect(x-8,y-6,rail+16,160,12,chrome)
        var row = self.mapping.rows[self.index]
        var saved = min(Float32(110),rail/5)
        var group = rail-saved-4
        var side = min(Float32(108),(group-120)/2)
        var cx = x+group/2
        h.button(PREVIOUS,x,y,side,44,"Previous" if side >= 78 else "Prev","",h.STYLE_TOOL,panel,paper,14)
        h.button(NEXT,x+group-side,y,side,44,"Next","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(PREVIOUS,len(self.mapping.rows)>1,False)
        h.control_state(NEXT,len(self.mapping.rows)>1,False)
        h.button(sw.SHOW,x+rail-saved,y,saved,44,"Swatches" if saved >= 80 else "Colors","",h.STYLE_TOOL,panel,paper,14)
        h.rect(cx-54,y,44,44,10,paper)
        h.rect(cx-52,y+2,40,40,8,row.source | 255)
        h.text(5,cx-10,y,20,44,"→",18,align=h.ALIGN_CENTER,color=paper)
        h.button(COLOR,cx+10,y,44,44,"Replacement color","",h.STYLE_COLOR_WELL,row.target | 255,paper,0)
        h.control_state(COLOR,not row.pinned,False)
        var step = (rail+4)/Float32(6 if self.mapping.available else 5)
        h.button(PIN,x,y+52,step-4,44,"Unpin" if row.pinned else "Pin","",h.STYLE_TOOL,
                 accent if row.pinned else panel,chrome if row.pinned else paper,14)
        h.control_state(PIN,True,row.pinned)
        h.button(ROTATE,x+step,y+52,step-4,44,"Cycle colors" if step >= 108 else "Cycle","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(ROTATE,self.mapping.unlocked() >= 2,False)
        h.button(RESET,x+2*step,y+52,step-4,44,"Reset","",h.STYLE_TOOL,panel,paper,14)
        h.button(ADJUST,x+3*step,y+52,step-4,44,"Adjust","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(ADJUST,self.mapping.unlocked()>0,False)
        h.button(LIMIT,x+4*step,y+52,step-4,44,"Limit","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(LIMIT,can_limit(self.mapping),False)
        if self.mapping.available:
            var active = self.mapping.extended()
            var label = String("All paints" if step >= 88 else "Paints")
            if self.mapping.overflow:
                label = "Over 32" if step >= 78 else ">32"
            h.button(EXTRAS,x+5*step,y+52,step-4,44,label,"",h.STYLE_TOOL,
                     accent if active else panel,chrome if active else paper,14)
            h.control_state(EXTRAS,not self.mapping.overflow,active)
