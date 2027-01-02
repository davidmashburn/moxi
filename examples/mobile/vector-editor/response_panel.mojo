"""Pressure and nib controls. Only widths or the resulting outline enter the drawing."""
from moxi_vector.ink import ANGLE_DEGREES, ANGLE_ROUNDNESS, SOFT_PRESSURE, LINEAR_PRESSURE, FIRM_PRESSURE, MIN_MIDPOINT, MAX_MIDPOINT, pressure_response
from moxi_vector.taper import Taper, MIN_TIP, MAX_TIP
from moxi_vector.nib import Nib
from moxi import app_host as h

comptime CURVE = 754
comptime MIDPOINT = 755
comptime SOFT = 756
comptime LINEAR = 757
comptime FIRM = 758
comptime SMOOTH_PRESSURE = 802
comptime TIPS = 803
comptime START_TIP = 804
comptime END_TIP = 805
comptime ENDS = 733
comptime START_LENGTH = 734
comptime END_LENGTH = 735
comptime CLEAR_ENDS = 736
comptime SHOW = 360
comptime MINIMUM = 361
comptime SPEED = 362
comptime RESET = 363
comptime DONE = 364
comptime STEADY = 434
comptime ANGLE = 383
comptime ROUNDNESS = 384


def speed_setting(percent: Int) -> Float64:
    """Leave a small dead zone around the center to turn speed off."""
    return Float64(percent-50)/50 if abs(percent-50) > 2 else 0


def speed_label(speed: Float64, compact: Bool) -> String:
    var mode = "Thin" if speed > 0 else "Bold" if speed < 0 else "Off"
    var label = String("" if compact else "Fast · ",mode)
    if speed != 0:
        label += String(" ",Int(100*abs(speed)+0.5),"%")
    return label^


@fieldwise_init
struct TunePage(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime BASIC = Self(0)
    comptime ENDS = Self(1)
    comptime CURVE = Self(2)
    comptime TIPS = Self(3)

    def at_ends(self) -> Bool:
        return self == Self.ENDS or self == Self.TIPS


def impression(x: Float32, y: Float32, ux: Float32, uy: Float32, vx: Float32, vy: Float32):
    """Four cubics in the oriented basis. The same reflection applies to both axes."""
    var k = Float32(0.5522847498307936)
    h.path_move(x+ux,y+uy)
    h.path_cubic(x+ux+k*vx,y+uy+k*vy,x+vx+k*ux,y+vy+k*uy,x+vx,y+vy)
    h.path_cubic(x+vx-k*ux,y+vy-k*uy,x-ux+k*vx,y-uy+k*vy,x-ux,y-uy)
    h.path_cubic(x-ux-k*vx,y-uy-k*vy,x-vx-k*ux,y-vy-k*uy,x-vx,y-vy)
    h.path_cubic(x-vx+k*ux,y-vy+k*uy,x+ux-k*vx,y+uy-k*vy,x+ux,y+uy)
    h.path_close()


struct Response(ImplicitlyCopyable):
    var taper: Taper
    var midpoint: Int
    var minimum: Float64
    var speed: Float64
    var steady: Bool
    var smooth_pressure: Bool
    var angle: Int
    var roundness: Int

    def __init__(out self, *, angled: Bool = False):
        self.taper = Taper()
        self.midpoint = LINEAR_PRESSURE
        self.minimum = 0.1
        self.speed = 0
        self.steady = False
        self.smooth_pressure = False
        self.angle = ANGLE_DEGREES
        self.roundness = ANGLE_ROUNDNESS if angled else 100

    def nib(self) -> Nib:
        return Nib(self.angle,self.roundness)

    def action(mut self, id: Int, value: Float32, *, angled: Bool = False):
        var percent = Int(h.clamp(value,0,1)*100+0.5)
        if id == MIDPOINT:
            self.midpoint = MIN_MIDPOINT+Int(h.clamp(value,0,1)*Float32(MAX_MIDPOINT-MIN_MIDPOINT)+0.5)
        elif id == SOFT:
            self.midpoint = SOFT_PRESSURE
        elif id == LINEAR:
            self.midpoint = LINEAR_PRESSURE
        elif id == FIRM:
            self.midpoint = FIRM_PRESSURE
        elif id == MINIMUM:
            self.minimum = Float64(max(1,percent))/100
        elif id == SPEED:
            self.speed = speed_setting(percent)
        elif id == ANGLE:
            self.angle = Int(h.clamp(value,0,1)*180+0.5)-90
        elif id == ROUNDNESS:
            self.roundness = max(5,percent)
        elif id == SMOOTH_PRESSURE:
            self.smooth_pressure = not self.smooth_pressure
        elif id == STEADY:
            self.steady = not self.steady
        elif id == START_LENGTH:
            self.taper.start = (percent+1)//2
        elif id == END_LENGTH:
            self.taper.end = (percent+1)//2
        elif id == START_TIP or id == END_TIP:
            var tip = MIN_TIP+Int(h.clamp(value,0,1)*Float32(MAX_TIP-MIN_TIP)+0.5)
            if id == START_TIP:
                self.taper.start_tip = tip
            else:
                self.taper.end_tip = tip
        elif id == CLEAR_ENDS:
            self.taper = Taper()
        elif id == RESET:
            self = Self(angled=angled)

    def nib_controls(self, x: Float32, row: Float32, rail: Float32, idle: Bool,
                     panel: UInt32, paper: UInt32, accent: UInt32):
        var compact = rail < 470
        var label = Float32(92 if compact else 172)
        var right = Float32(64 if compact else 96)
        var tip = self.nib()
        var preview = rail >= 230
        var diameter = Float32(min(right-10,68) if preview else 0)
        var preview_width = right if preview else Float32(0)
        var u = tip.point(Float64(diameter)*0.5,0)
        var v = tip.point(0,Float64(diameter)*0.5)
        if preview:
            h.path_begin()
            impression(x+rail-right/2,row+47,Float32(u.x),Float32(u.y),Float32(v.x),Float32(v.y))
            h.path_paint_rgba(accent)
        h.text(10,x+4,row,label-4,44,String("Angle ",self.angle,"°"),14,weight=h.WEIGHT_BOLD,color=paper)
        h.text(11,x+4,row+50,label-4,44,String("Ratio " if compact else "Roundness ",self.roundness,"%"),
               14,weight=h.WEIGHT_BOLD,color=paper)
        h.slider(ANGLE,x+label,row,rail-label-preview_width-8,44,"Nib angle",Float32(self.angle+90)/180,accent,panel)
        h.slider(ROUNDNESS,x+label,row+50,rail-label-preview_width-8,44,"Nib roundness",Float32(self.roundness)/100,accent,panel)
        h.control_state(ANGLE,idle,False)
        h.control_state(ROUNDNESS,idle,False)

    def curve_controls(self, x: Float32, y: Float32, rail: Float32, idle: Bool,
                       chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var compact = rail < 400
        var graph = Float32(60 if compact else 96)
        var label = Float32(44 if compact else 136)
        var right = Float32(60 if compact else 96)
        var w = graph-12
        h.rect(x,y,graph,44,8,panel)
        h.line(x+6,y+38,x+graph-6,y+6,1,chrome)
        var last = y+38
        for i in range(1,25):
            var level = Float32(pressure_response(Float64(i)/24,self.midpoint))
            var next_y = y+38-level*32
            h.line(x+6+w*Float32(i-1)/24,last,x+6+w*Float32(i)/24,next_y,2,accent)
            last = next_y
        h.rect(x+graph/2-3,y+35-Float32(self.midpoint)*0.32,6,6,3,paper)
        h.text(4,x+graph+6,y,label-6,44,String("" if compact else "At half · ",self.midpoint,"%"),
               14,weight=h.WEIGHT_BOLD,color=paper)
        var value = Float32(self.midpoint-MIN_MIDPOINT)/Float32(MAX_MIDPOINT-MIN_MIDPOINT)
        h.slider(MIDPOINT,x+graph+label,y,rail-graph-label-right-8,44,"Half pressure response",value,accent,panel)
        h.control_state(MIDPOINT,idle,False)
        h.button(DONE,x+rail-right,y,right,44,"Done","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(DONE,idle,False)
        var filter_width = Float32(64 if compact else 144)
        var step = (rail-filter_width)/4
        for i in range(3):
            var key = Int32(SOFT+i)
            var selected = self.midpoint == (SOFT_PRESSURE if i == 0 else LINEAR_PRESSURE if i == 1 else FIRM_PRESSURE)
            h.button(key,x+step*Float32(i),y+50,step-4,44,"Soft" if i == 0 else "Linear" if i == 1 else "Firm",
                     "",h.STYLE_TOOL,accent if selected else panel,chrome if selected else paper,14)
            h.control_state(key,idle,selected)
        h.button(SMOOTH_PRESSURE,x+step*3,y+50,filter_width,44,"Smooth" if compact else "Smooth pressure",
                 "",h.STYLE_TOOL,accent if self.smooth_pressure else panel,chrome if self.smooth_pressure else paper,14)
        h.control_state(SMOOTH_PRESSURE,idle,self.smooth_pressure)
        h.button(CURVE,x+rail-step+4,y+50,step-4,44,"Tune","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(CURVE,idle,False)

    def controls(self, left: Float32, y: Float32, span: Float32, idle: Bool,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32, show_nib: Bool = False, wide: Bool = False,
                 page: TunePage = TunePage.BASIC):
        var split = show_nib and wide
        var extra = Float32(100 if show_nib and not split else 0)
        var rail = min((span-8)/2,span-276) if split else span
        var x = left
        h.rect(x-8,y-8-extra,span+16,120+extra,14,chrome)
        var compact = rail < 470
        var label = Float32(92 if compact else 172)
        var right = Float32(64 if compact else 96)
        if show_nib:
            self.nib_controls(x,y-extra,rail,idle,panel,paper,accent)
            if split:
                x += rail+8
                rail = span-rail-8
        # The split landscape pane can be just 268 points wide. Preserve
        # a 44-point track for both sliders, including speed and pressure.
        if rail < 276:
            right = 60
        if page == TunePage.CURVE:
            self.curve_controls(x,y,rail,idle,chrome,panel,paper,accent)
            return
        var ends = page.at_ends()
        var active = self.taper.enabled()
        h.button(ENDS,x+rail-2*right-4,y+50,right,44,"Tune" if ends else "Ends","",h.STYLE_TOOL,
                 accent if active else panel,chrome if active else paper,14)
        h.control_state(ENDS,idle,ends)
        h.button(DONE,x+rail-right,y+50,right,44,"Done","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(DONE,idle,False)
        var track = rail-label-2*right-12
        if ends:
            var tips = page == TunePage.TIPS
            var toggle = Float32(46 if compact else 76)
            h.button(TIPS,x,y,toggle,44,("Ends" if compact else "Lengths") if tips else "Tips","",h.STYLE_TOOL,
                     accent if tips else panel,chrome if tips else paper,14)
            h.control_state(TIPS,idle,tips)
            var first = self.taper.start_tip if tips else self.taper.start
            var last = self.taper.end_tip if tips else self.taper.end
            var offset = MIN_TIP if tips else 0
            var span_value = Float32(MAX_TIP-MIN_TIP if tips else 50)
            var k1 = Int32(START_TIP if tips else START_LENGTH)
            var k2 = Int32(END_TIP if tips else END_LENGTH)
            if compact:
                h.text(12,x+toggle+4,y+4,label-toggle-4,16,"Start",12,color=paper)
            h.text(4,x+toggle+4,y+Float32(19 if compact else 0),label-toggle-4,Float32(22 if compact else 44),
                   String("" if compact else "Start ",first,"%"),14,weight=h.WEIGHT_BOLD,color=paper)
            h.text(5,x+4,y+50,label-4,44,String("End ",last,"%"),14,weight=h.WEIGHT_BOLD,color=paper)
            h.slider(k1,x+label,y,track,44,"Start tip width" if tips else "Start taper",
                     Float32(first-offset)/span_value,accent,panel)
            h.slider(k2,x+label,y+50,track,44,"End tip width" if tips else "End taper",
                     Float32(last-offset)/span_value,accent,panel)
            h.button(CLEAR_ENDS,x+rail-right,y,right,44,"Off","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(k1,idle,False)
            h.control_state(k2,idle,False)
            h.control_state(CLEAR_ENDS,idle,False)
            # A constant-pressure stroke, drawn left to right.
            var u = x+rail-2*right
            var w = right-12
            var cy = y+22
            var start = u+w*Float32(self.taper.start)/100
            var end = u+w*(1-Float32(self.taper.end)/100)
            var a = Float32(self.taper.factor(0))*9
            var b = Float32(self.taper.factor(1))*9
            h.path_begin()
            h.path_move(u,cy-a)
            h.path_line(start,cy-9)
            h.path_line(end,cy-9)
            h.path_line(u+w,cy-b)
            h.path_line(u+w,cy+b)
            h.path_line(end,cy+9)
            h.path_line(start,cy+9)
            h.path_line(u,cy+a)
            h.path_close()
            h.path_paint_rgba(accent)
            return
        var curved = self.midpoint != LINEAR_PRESSURE or self.smooth_pressure
        var button = Float32(50 if compact else 76)
        h.button(CURVE,x,y,button,44,"Curve","",h.STYLE_TOOL,accent if curved else panel,chrome if curved else paper,14)
        h.control_state(CURVE,idle,curved)
        var pressure = String("" if compact else "Min ",Int(100*self.minimum+0.5),"%")
        var speed = speed_label(self.speed,compact)
        if compact:
            h.text(12,x+button+4,y+4,label-button-4,16,"Min",12,color=paper)
        h.text(4,x+button+4,y+Float32(19 if compact else 0),label-button-4,Float32(22 if compact else 44),
               pressure,13,weight=h.WEIGHT_BOLD,color=paper)
        h.text(5,x+4,y+50,label-4,44,speed,14,weight=h.WEIGHT_BOLD,color=paper)
        h.slider(MINIMUM,x+label,y,rail-label-2*right-12,44,"Minimum pressure width",Float32(self.minimum),accent,panel)
        h.slider(SPEED,x+label,y+50,track,44,"Speed response",Float32(0.5+self.speed*0.5),accent,panel)
        h.button(STEADY,x+rail-2*right-4,y,right,44,"Steady","",h.STYLE_TOOL,
                 accent if self.steady else panel,chrome if self.steady else paper,14)
        h.control_state(STEADY,idle,self.steady)
        h.button(RESET,x+rail-right,y,right,44,"Reset","",h.STYLE_TOOL,panel,paper,14)
        for id in range(MINIMUM,RESET+1):
            h.control_state(Int32(id),idle,False)
