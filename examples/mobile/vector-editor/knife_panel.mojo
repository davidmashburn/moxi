"""A gesture cuts only on release. Keep earlier results on pointer cancellation."""
from moxi import app_host as h
from moxi_vector.bezier import BezierPath
from moxi_vector.ink import InkVertex, InkSample
from moxi_vector.knife import slice_path, erase_fill, MAX_SOURCE
from moxi_vector.reduce import reduce_ink, InkReductionOptions
from moxi_vector.studio import Studio, measure_curve
import response_panel as rp
from pen import draw_path

comptime SHOW = 528
comptime FREEHAND = 529
comptime STRAIGHT = 530
comptime COMPARE = 531
comptime CANCEL = 532
comptime APPLY = 533
comptime ERASE = 592
comptime DIAMETER = 593
comptime PRESSURE = 594
comptime NEXT_CUT = 642
comptime UNDO_CUT = 643
comptime TIP = 644
comptime MAX_CUTS = 16
comptime MIN_DIAMETER = 4
comptime MAX_DIAMETER = 64
comptime MAX_SAMPLES = 4096


struct KnifePanel(Movable):
    var slot: Int
    var active: Bool
    var pointer: Int
    var stylus: Bool
    var straight: Bool
    var erasing: Bool
    var erase_only: Bool
    var tip: rp.Response
    var tuning: Bool
    var diameter: Int
    var pressure: Bool
    var original: Bool
    var trail: List[InkVertex]
    var gesture: List[InkVertex]
    var pieces: List[BezierPath]
    # Each kept entry owns its contour. Only the latest gesture is adjustable.
    var cuts: List[BezierPath]
    var overflow: Bool
    var title: String

    def __init__(out self, slot: Int, erase_only: Bool = False):
        self.slot = slot
        self.active = False
        self.pointer = 0
        self.stylus = False
        self.straight = False
        self.erasing = erase_only
        self.erase_only = erase_only
        self.tip = rp.Response()
        self.tuning = False
        self.diameter = 24
        self.pressure = False
        self.original = False
        self.trail = List[InkVertex]()
        self.gesture = List[InkVertex]()
        self.pieces = List[BezierPath]()
        self.cuts = List[BezierPath]()
        self.overflow = False
        self.title = "Tap or sweep to erase" if erase_only else "Swipe through the shape"

    def visible(self) -> Bool:
        return not self.original and (len(self.cuts) > 0 or (not self.active and len(self.pieces) > 0))

    def base_visible(self) -> Bool:
        return len(self.cuts) > 0 and (self.active or not len(self.pieces))

    def shown_count(self) -> Int:
        return 1 if self.base_visible() else len(self.pieces)

    def shown(self, i: Int) -> ref[origin_of(self.cuts[0],self.pieces[0])] BezierPath:
        if self.base_visible():
            return self.cuts[len(self.cuts)-1]
        return self.pieces[i]

    def can_apply(self) -> Bool:
        return (not self.original and not self.active and not self.overflow and
                (len(self.pieces) > 0 or (len(self.cuts) > 0 and not len(self.gesture))))

    def can_keep(self) -> Bool:
        return (self.erasing and self.can_apply() and len(self.pieces) == 1
                and self.pieces[0].count() <= MAX_SOURCE and len(self.cuts)+1 < MAX_CUTS)

    def prompt(mut self):
        if len(self.cuts):
            self.title = String("Cut ",len(self.cuts)+1," · Tap or sweep")
        else:
            self.title = "Tap or sweep to erase" if self.erasing else "Swipe through the shape"

    def keep(mut self):
        if self.can_keep():
            self.cuts.append(self.pieces.pop())
            self.gesture.clear()
            self.prompt()

    def undo_cut(mut self):
        if self.original or self.active or not len(self.cuts):
            return
        if self.overflow or len(self.gesture):
            self.overflow = False
            self.gesture.clear()
            self.pieces.clear()
        else:
            _ = self.cuts.pop()
        self.prompt()

    def footprint(self, samples: List[InkVertex], scale: Float64) -> List[InkVertex]:
        # Keep the measured pressure in the original gesture so switching
        # size, direction or tool after lift needs no new input.
        var n = len(samples)
        var ends = self.straight and n > 2
        var result = List[InkVertex](capacity=2 if ends else n)
        for i in range(2 if ends else n):
            var p = samples[n-1 if ends and i else i]
            var factor = p.width if self.pressure else Float64(1)
            result.append(InkVertex(p.x,p.y,Float64(self.diameter)*factor/scale))
        return result^

    def preview(mut self, book: Studio, scale: Float64):
        self.original = False
        self.pieces.clear()
        var n = len(self.gesture)
        if self.overflow:
            return
        if not n or (not self.erasing and n < 2):
            self.prompt()
            return
        try:
            var row = Int(book.marks[self.slot].curve)
            var paint = book.path_paint(self.slot)
            if self.erasing:
                var brush = self.footprint(self.gesture,scale)
                var result = (erase_fill(self.cuts[len(self.cuts)-1],brush,scale,self.tip.nib())
                              if len(self.cuts) else erase_fill(book.curves[row],brush,scale,self.tip.nib()))
                _ = measure_curve(result,paint.width,True,paint.outline)
                self.pieces.append(result^)
                self.title = String("Cut ",len(self.cuts)+1," of ",MAX_CUTS) if len(self.cuts) else "Erase fill"
                return
            var blade = List[InkVertex]()
            if self.straight:
                blade.append(self.gesture[0])
                blade.append(self.gesture[n-1])
            else:
                var center = self.gesture.copy()
                for i in range(n):
                    center[i].width = 1
                var reduced = reduce_ink(center,List[Int](),InkReductionOptions(0.4/scale,0,128))
                swap(blade,reduced.points)
            var parts = slice_path(book.curves[row],blade,scale)
            for i in range(len(parts)):
                _ = measure_curve(parts[i],paint.width,True,paint.outline)
            self.pieces = parts^
            self.title = String("Knife · ",len(self.pieces)," pieces")
        except error:
            self.title = String(error)

    def sample(mut self, book: Studio, p: InkSample, scale: Float64, id: Int,
               stylus: Bool, begin: Bool, end: Bool, cancel: Bool, measured: Bool):
        if begin:
            if self.active and (not stylus or self.stylus):
                return
            self.active = True
            self.stylus = stylus
            self.pointer = id
            self.trail.clear()
        if not self.active or self.stylus != stylus or self.pointer != id:
            return
        if cancel or not p.valid():
            self.active = False
            return
        var at = book.offset(self.slot)
        var n = len(self.trail)
        var factor = Float64(1)
        if stylus and measured:
            factor = max(0.1,min(1.0,p.pressure))
        if end and n and (not measured or p.pressure <= 0):
            factor = self.trail[n-1].width
        var v = InkVertex(p.x-at.x,p.y-at.y,factor)
        if (not n or max(abs(self.trail[n-1].x-v.x),abs(self.trail[n-1].y-v.y))*scale >= (0.001 if end else 0.35)):
            if n >= MAX_SAMPLES:
                self.active = False
                self.pieces.clear()
                self.gesture.clear()
                self.overflow = True
                self.title = "Try a shorter cut"
                return
            self.trail.append(v)
        elif measured and not end:
            self.trail[n-1].width = max(factor,self.trail[n-1].width)
        if end:
            self.active = False
            self.overflow = False
            swap(self.trail,self.gesture)
            self.preview(book,scale)

    def overlay(self, x: Float32, y: Float32, scale: Float32):
        if self.active:
            var n = len(self.trail)
            for i in range(1,n):
                var a = self.trail[i-1]
                var b = self.trail[n-1 if self.straight else i]
                h.line(x+scale*Float32(a.x),y+scale*Float32(a.y),
                       x+scale*Float32(b.x),y+scale*Float32(b.y),2.5,0xDE216EFF)
                if self.straight:
                    break
        elif self.visible():
            for i in range(self.shown_count()):
                draw_path(self.shown(i),x,y,scale,0xDE216EFF,1.5/Float64(scale))

    def controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32, writable: Bool):
        var y = bottom-44
        var extra = Float32(52 if self.erasing else 0)
        h.rect(x-8,y-6-extra,rail+16,106+extra,12,chrome)
        if self.tuning:
            self.tip.nib_controls(x,y-extra,rail-68,not self.active,panel,paper,accent)
            h.button(rp.RESET,x+rail-64,y-extra,64,44,"Reset","",h.STYLE_TOOL,panel,paper,14)
            h.button(TIP,x+rail-64,y,64,44,"Back","",h.STYLE_TOOL,accent,chrome,14)
            h.control_state(rp.RESET,not self.active,False)
            h.control_state(TIP,not self.active,False)
        else:
            if self.erasing:
                h.text(8,x,y-extra,60,44,String(self.diameter," pt"),14,color=paper)
                h.slider(DIAMETER,x+58,y-extra,rail-208,44,"Cut diameter",
                         Float32(self.diameter-MIN_DIAMETER)/Float32(MAX_DIAMETER-MIN_DIAMETER),accent,panel)
                h.control_state(DIAMETER,not self.active,False)
                h.button(TIP,x+rail-144,y-extra,52,44,"Tip","",h.STYLE_TOOL,
                         accent if self.tip.roundness < 100 else panel,chrome if self.tip.roundness < 100 else paper,14)
                h.control_state(TIP,not self.active,self.tip.roundness < 100)
                h.button(PRESSURE,x+rail-88,y-extra,88,44,"Pressure","",h.STYLE_TOOL,
                         accent if self.pressure else panel,chrome if self.pressure else paper,14)
                h.control_state(PRESSURE,not self.active,self.pressure)
            var step = (rail+4)/Float32(4 if self.erasing else 3)
            for i in range(2):
                var chosen = self.straight == (i == 1)
                h.button(Int32(FREEHAND+i),x+Float32(i)*step,y,step-4,44,"Straight" if i else "Freehand","",
                         h.STYLE_TOOL,accent if chosen else panel,chrome if chosen else paper,14)
                h.control_state(Int32(FREEHAND+i),not self.active,chosen)
            if len(self.cuts):
                h.button(UNDO_CUT,x+step*2,y,step-4,44,"Undo cut","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(UNDO_CUT,not self.active and not self.original,False)
            else:
                h.button(ERASE,x+step*2,y,step-4,44,"Erase","",h.STYLE_TOOL,
                         accent if self.erasing else panel,chrome if self.erasing else paper,14)
                h.control_state(ERASE,not self.active and not self.erase_only,self.erasing)
            if self.erasing:
                h.button(NEXT_CUT,x+step*3,y,step-4,44,"Next cut","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(NEXT_CUT,self.can_keep(),False)
        var step = (rail+4)/3
        y += 52
        h.button(CANCEL,x,y,step-4,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
        h.button(COMPARE,x+step,y,step-4,44,("Preview" if self.erasing else "Pieces") if self.original else "Original","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(COMPARE,not self.active and self.shown_count() > 0,self.original)
        h.button(APPLY,x+2*step,y,step-4,44,"Apply","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(APPLY,writable and self.can_apply(),False)
