"""Temporary point lettering. Only the finished outlines enter the document."""
from moxi import app_host as h
from moxi_vector.lettering import (
    Lettering, lettering, Baseline, glyph_index, MAX_LETTERS, TRACK_MIN, TRACK_MAX,
)
from pen import draw_path

comptime TYPE = 442
comptime FIELD = 443
comptime ACCEPT = 444
comptime CANCEL = 445
comptime SHAPES = 446
comptime EDIT = 447
comptime SIZE = 448
comptime TRACK = 449
comptime ALIGN = 450
comptime LAST = ALIGN+2
comptime KERN = 1498
comptime MIN_SIZE = 8
comptime MAX_SIZE = 320


struct LetterTool(Movable):
    var selected: Bool
    var editing: Bool
    var value: String
    var saved: String
    var error: String
    var size: Int
    var tracking: Int
    var kerning: Bool
    var saved_kerning: Bool
    var anchor: Baseline
    var line: Lettering

    def __init__(out self):
        self.selected = False
        self.editing = False
        self.value = String()
        self.saved = String()
        self.error = String()
        self.size = 96
        self.tracking = 0
        self.kerning = False
        self.saved_kerning = False
        self.anchor = Baseline.START
        self.line = Lettering()

    def refresh(mut self):
        self.line = Lettering()
        self.error = String()
        if self.value.count_codepoints() > MAX_LETTERS:
            self.error = "Use up to 64 characters"
            return
        for c in self.value.codepoints():
            if glyph_index(ord(String(c))) < 0:
                self.error = "Use Latin letters or common punctuation"
                return
        try:
            self.line = lettering(self.value,self.tracking,self.kerning)
        except:
            self.error = "Enter some visible letters"

    def input(mut self, value: String):
        if not self.editing:
            return
        if value.byte_length() > MAX_LETTERS*4:
            self.value = String()
            self.line = Lettering()
            self.error = "Use up to 64 characters"
            return
        self.value = value
        self.refresh()

    def action(mut self, id: Int, x: Float32):
        if self.editing:
            if id == CANCEL:
                self.value = self.saved
                self.kerning = self.saved_kerning
                self.refresh()
                self.editing = False
            elif id == KERN:
                self.kerning = not self.kerning
                self.refresh()
            elif id == ACCEPT and self.line.path.count():
                self.selected = True
                self.editing = False
            return
        if id == TYPE or id == EDIT:
            self.saved = self.value
            self.saved_kerning = self.kerning
            self.error = String()
            self.editing = True
        elif id == SHAPES:
            self.selected = False
        elif ALIGN <= id <= LAST:
            self.anchor = Baseline(id-ALIGN)
        elif x >= 0 and x <= 1:
            if id == SIZE:
                self.size = MIN_SIZE+Int(x*Float32(MAX_SIZE-MIN_SIZE)+0.5)
            elif id == TRACK:
                self.tracking = TRACK_MIN+Int(x*Float32(TRACK_MAX-TRACK_MIN)+0.5)
                self.refresh()

    def editor(self, width: Float32, top: Float32,
               panel: UInt32, paper: UInt32, accent: UInt32, chrome: UInt32):
        var rail = min(width-16,Float32(650))
        var left = (width-rail)/2
        h.rect(0,top-8,width,166,0,chrome)
        h.text_field(FIELD,left,top,rail,44,self.value,"Enter lettering","Lettering",18,paper,chrome,accent)
        var ready = self.line.path.count() > 0
        if ready:
            var scale = min(Float32(0.042),(rail-20)/Float32(self.line.advance))
            h.clip(left,top+46,rail,54,0)
            draw_path(self.line.path,left+(rail-Float32(self.line.advance)*scale)/2,top+84,scale,paper,1,True)
            h.pop_clip()
        else:
            h.text(8,left,top+48,rail,44,self.error if self.error else String("Up to 64 characters · Latin alphabet"),
                   14,color=paper,align=h.ALIGN_CENTER)
        var step = (rail+4)/3
        h.button(CANCEL,left,top+102,step-4,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
        h.button(KERN,left+step,top+102,step-4,44,"Kerning","",h.STYLE_TOOL,
                 accent if self.kerning else panel,chrome if self.kerning else paper,14)
        h.control_state(KERN,True,self.kerning)
        h.button(ACCEPT,left+2*step,top+102,step-4,44,"Use outlines","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(ACCEPT,ready,False)

    def controls(self, left: Float32, bottom: Float32, rail: Float32, idle: Bool,
                 panel: UInt32, paper: UInt32, accent: UInt32, chrome: UInt32,
                 on_path: Bool = False, sliding: Bool = False):
        var y = bottom-47
        var step = (rail+4)/5
        h.rect(left-8,bottom-105,rail+16,112,14,chrome)
        for i in range(5):
            var name = String(("Cancel" if on_path else "Shapes") if i == 0 else "Text" if i == 1 else "Left" if i == 2 else "Center" if i == 3 else "Right")
            var selected = not sliding and i == 2+self.anchor.value
            var key = Int32((CANCEL if on_path else SHAPES) if i == 0 else EDIT if i == 1 else ALIGN+i-2)
            h.button(key,left+Float32(i)*step,y,step-4,44,name,"",h.STYLE_TOOL,
                     accent if selected else panel,chrome if selected else paper,14)
            h.control_state(key,idle,selected)
        var half = rail/2
        for i in range(2):
            var x = left+Float32(i)*half
            var label = String("Size ",self.size) if not i else String("Gap ",self.tracking)
            var key = Int32(SIZE if not i else TRACK)
            var value = (Float32(self.size-MIN_SIZE)/Float32(MAX_SIZE-MIN_SIZE) if not i
                         else Float32(self.tracking-TRACK_MIN)/Float32(TRACK_MAX-TRACK_MIN))
            h.text(Int32(9+i),x,y-50,70,44,label,13,color=paper)
            h.slider(key,x+62,y-50,half-70,44,"Type size" if not i else "Letter spacing",value,accent,panel)
            h.control_state(key,idle,False)
