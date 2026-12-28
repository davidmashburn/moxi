"""Preview retained curves or choose an explicit conversion to lines."""
from moxi import app_host as h
from moxi_vector.bezier import BezierPath
from moxi_vector.boolean import BooleanOp
from moxi_vector.faces import Division
from moxi_vector.studio import Studio, measure_curve

comptime CURVES = 559
comptime FINE = 328
comptime MEDIUM = 329
comptime COARSE = 330
comptime COMPARE = 331
comptime CANCEL = 332
comptime APPLY = 333


struct MixPanel(Movable):
    var upper: Int
    var lower: Int
    var op: BooleanOp
    var target: Int
    var hidden: Int
    var scale: Float64
    var precision: Int
    var parts: Optional[Division]
    var path: BezierPath
    var available: Bool
    var original: Bool

    def __init__(out self, book: Studio, upper: Int, lower: Int, op: BooleanOp, scale: Float64):
        self.upper = upper
        self.lower = lower
        self.op = op
        self.target = lower if op == BooleanOp.MINUS_FRONT else upper
        self.hidden = upper if self.target == lower else lower
        self.scale = scale
        self.precision = MEDIUM
        self.parts = None
        self.path = BezierPath()
        self.available = False
        self.original = False
        self.preview(book,CURVES)

    def tolerance(self) -> Float64:
        return Float64(0.1 if self.precision == FINE else (0.25 if self.precision == MEDIUM else 1.0))/self.scale

    def preview(mut self, book: Studio, precision: Int):
        self.original = False
        self.available = False
        self.parts = None
        self.path = BezierPath()
        self.precision = precision
        try:
            if self.op == BooleanOp.DIVIDE:
                var parts = book.divide_preview(self.upper,self.lower,self.tolerance(),precision == CURVES)
                for side in range(2):
                    var paint = book.path_paint(self.upper if side == 0 else self.lower)
                    ref pieces = parts.front if side == 0 else parts.back
                    for i in range(len(pieces)):
                        _ = measure_curve(pieces[i],paint.width,True,paint.outline)
                self.parts = parts^
            else:
                self.path = book.mix_preview(self.upper,self.lower,self.op,self.tolerance(),precision == CURVES)
                _ = measure_curve(self.path,book.path_paint(self.target).width,True,book.path_paint(self.target).outline)
            self.available = True
        except:
            pass

    def showing(self) -> Bool:
        return self.available and not self.original

    def title(self) -> String:
        if not self.available:
            if self.precision == CURVES:
                return String("Check overlap or try lines")
            return String("Check overlap · 256 input nodes max")
        if self.parts:
            return String("Divide into ",len(self.parts.value().front)+len(self.parts.value().back)," pieces")
        if self.precision == CURVES:
            return String("Keep curves · ",self.path.count()," nodes")
        return String("Curves to lines · ",self.path.count()," nodes")

    def controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32, writable: Bool):
        var y = bottom-46
        h.rect(x-8,y-6,rail+16,56,12,chrome)
        var step = (rail+4)/4
        for i in range(4):
            var id = CURVES if i == 0 else FINE+i-1
            var chosen = self.precision == id
            var name = String("Curves" if id == CURVES else "0.1 pt" if id == FINE else ("0.25 pt" if id == MEDIUM else "1 pt"))
            h.button(Int32(id),x+Float32(i)*step,y,step-4,44,name,"",h.STYLE_TOOL,
                     accent if chosen else panel,chrome if chosen else paper,14)
            h.control_state(Int32(id),True,chosen)
        step = (rail+4)/3
        y = bottom+8
        h.button(CANCEL,x,y,step-4,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
        h.button(COMPARE,x+step,y,step-4,44,"Preview" if self.original else "Original","",
                 h.STYLE_TOOL,panel,paper,14)
        h.control_state(COMPARE,self.available,False)
        var label = String("Apply lines" if step >= 100 else "To lines")
        if self.precision == CURVES:
            label = "Apply curves" if step >= 100 else "Apply"
        h.button(APPLY,x+2*step,y,step-4,44,label,"",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(APPLY,writable and self.showing(),False)
