"""Preview one repeat batch. Rebuild only the settings that changed."""
from moxi import app_host as h
from moxi import tool_icons as icons
from moxi_vector.studio import Studio
from along import Along, candidates

comptime SHOW = 457
comptime NEXT = 458
comptime TURN = 459
comptime COUNT = 460
comptime LESS = 461
comptime MORE = 462
comptime ANGLE = 463
comptime SIZE = 464
comptime CANCEL = 465
comptime ADD = 466


struct AlongPanel(Movable):
    var slots: List[Int]
    var guides: List[Int]
    var index: Int
    var layout: Optional[Along]
    var count: Int
    var limit: Int
    var turn: Bool
    var angle: Int
    var scale: Int
    var batch: Studio
    var title: String

    def __init__(out self, book: Studio, slots: List[Int]) raises:
        self.guides = candidates(book,slots)
        self.slots = slots.copy()
        self.index = 0
        self.layout = None
        self.count = 8
        self.limit = 2
        self.turn = True
        self.angle = 0
        self.scale = 100
        self.batch = Studio()
        self.title = String()
        self.choose(book)

    def choose(mut self, book: Studio):
        self.layout = None
        try:
            self.layout = Along(book,self.slots,self.guides[self.index])
            self.limit = self.layout.value().limit
            self.count = min(self.count,self.limit)
        except:
            self.title = "Try a simpler guide or motif"
            self.batch = Studio()
            return
        self.preview(book)

    def preview(mut self, book: Studio):
        self.batch = Studio()
        if not self.layout:
            return
        try:
            ref route = self.layout.value()
            self.batch = route.stage(book,self.count,self.turn,Float64(self.angle),Float64(self.scale)/100)
            self.title = String("Along · ",self.count," copies", " · Loop" if route.guide.closed else " · Open")
        except:
            self.title = "Try fewer copies or turn off Follow"

    def adjust(mut self, id: Int, x: Float32, book: Studio):
        if id == NEXT and len(self.guides) > 1:
            self.index = (self.index+1)%len(self.guides)
            self.choose(book)
            return
        var count = self.count
        var scale = self.scale
        var angle = self.angle
        if id == TURN:
            self.turn = not self.turn
        elif id == LESS or id == MORE:
            self.count = min(self.limit,max(2,self.count+(1 if id == MORE else -1)))
        elif id == COUNT and x >= 0 and x <= 1:
            self.count = 2+Int(Float32(self.limit-2)*x+0.5)
        elif id == SIZE and x >= 0 and x <= 1:
            self.scale = 25+Int(175*x+0.5)
            if abs(self.scale-100) < 4:
                self.scale = 100
        elif id == ANGLE and x >= 0 and x <= 1:
            self.angle = Int(360*x+0.5)-180
            for i in range(-2,3):
                if abs(self.angle-90*i) < 5:
                    self.angle = 90*i
        if id == TURN or self.count != count or self.scale != scale or self.angle != angle:
            self.preview(book)

    def controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32, writable: Bool):
        var y = bottom-148
        h.rect(x-8,y-6,rail+16,156,12,chrome)
        h.button(LESS,x,y,44,44,"Fewer copies",icons.DECREASE,h.STYLE_TOOL,panel,paper,14)
        h.control_state(LESS,self.count > 2,False)
        h.button(MORE,x+rail-44,y,44,44,"More copies",icons.INCREASE,h.STYLE_TOOL,panel,paper,14)
        h.control_state(MORE,self.count < self.limit,False)
        h.text(4,x+46,y,44,44,String(self.count),14,align=h.ALIGN_CENTER,color=paper)
        h.slider(COUNT,x+94,y,rail-146,44,"Copies along path",
                 Float32(self.count-2)/Float32(max(1,self.limit-2)),accent,panel)
        h.control_state(COUNT,self.limit > 2,False)
        var step = (rail+4)/2
        y += 50
        h.text(5,x,y,58,44,String(self.scale,"%"),14,color=paper)
        h.slider(SIZE,x+52,y,step-62,44,"Motif size",Float32(self.scale-25)/175,accent,panel)
        h.text(6,x+step,y,56,44,String(self.angle,"°"),14,color=paper)
        h.slider(ANGLE,x+step+52,y,step-60,44,"Motif angle",Float32(self.angle+180)/360,accent,panel)
        y += 50
        h.button(NEXT,x,y,step-4,44,String("Guide ",self.index+1,"/",len(self.guides)),"",h.STYLE_TOOL,panel,paper,14)
        h.control_state(NEXT,len(self.guides)>1,False)
        h.button(TURN,x+step,y,step-4,44,"Follow","",h.STYLE_TOOL,
                 accent if self.turn else panel,chrome if self.turn else paper,14)
        h.control_state(TURN,True,self.turn)
        h.button(CANCEL,x,bottom+8,step-4,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
        h.button(ADD,x+step,bottom+8,step-4,44,"Add copies","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(ADD,writable and len(self.batch.marks)>0,False)
