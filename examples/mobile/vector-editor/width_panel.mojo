"""Preview one bounded pressure profile in paint order, separate from author ink."""
import profile_panel as profiles
import trim_panel as tr
from moxi import app_host as h
from moxi_vector.local_width import pick_width, detailed_widths
from moxi_vector.trim import ink_at
from moxi_vector.ink import InkVertex
from moxi_vector.widths import Profile, WidthEdit, profile_widths, WIDTH_LIMIT, WidthStamp, WidthGrips, WidthSplit, refine_widths

comptime DETAIL = profiles.BACK+1
comptime REDUCE = 501
comptime WARP = 499
comptime CAPTURE = 345
comptime RECALL = 346
comptime REVERSE = 347
comptime LOCAL = 286
comptime REACH = 287
comptime SHOW = 228
comptime FIRST = 229
comptime SCALE = 234
comptime TIP = 235
comptime APPLY = 236
comptime CANCEL = 237


@fieldwise_init
struct WidthDrag(ImplicitlyCopyable):
    var pointer: Int
    var stylus: Bool
    var center: Float64
    var percent: Int
    var side: Int
    var x: Float64
    var y: Float64
    var grips: WidthGrips


struct WidthPanel(Movable):
    var drag: Optional[WidthDrag]
    var inset: Float32
    var library: Optional[profiles.Library]
    var recalled: WidthStamp
    var number: Int
    var trimming: Optional[tr.TrimPanel]
    var profile: Profile
    var borrowed: Bool
    var detail: Bool
    var splits: List[WidthSplit]
    var reverse: Bool
    var percent: Int
    var center: Float64
    var reach: Int
    var tip: Int
    var edit: WidthEdit
    var baseline: List[InkVertex]
    var preview: List[InkVertex]
    var changed: Bool
    var available: Bool
    var distinct: Bool
    var interior: Bool

    def __init__(out self, slot: Int, source: List[InkVertex], center: Int = 0) raises:
        if not 1 <= len(source) <= WIDTH_LIMIT or not 0 <= center < len(source):
            raise Error("Stroke too long")
        self.drag = None
        self.inset = 152
        self.library = None
        self.recalled = WidthStamp()
        self.number = 0
        self.trimming = None
        self.profile = Profile.PRESSURE
        self.borrowed = False
        self.detail = False
        self.splits = List[WidthSplit]()
        self.reverse = False
        self.percent = 100
        self.center = Float64(center)
        self.reach = 25
        self.tip = 10
        self.edit = WidthEdit(slot,List[Float64]())
        self.baseline = List[InkVertex]()
        self.preview = source.copy()
        self.changed = False
        self.available = True
        self.distinct = False
        self.interior = False
        for i in range(1,len(source)):
            if source[i].x != source[i-1].x or source[i].y != source[i-1].y:
                self.interior = self.distinct
                self.distinct = True

    def title(self) -> String:
        if self.available:
            if len(self.baseline):
                return "To ink replaces Pen nodes"
            if self.profile == Profile.LOCAL and not len(self.splits):
                return "Pull stroke or drag a dot"
            if self.uses_detail():
                var added = len(self.splits)
                return String("Detail · +",added," point" if added == 1 else " points")
            return "Stroke width"
        if self.detail and not self.needs_detail():
            return "Reduce width or disable Detail"
        if self.profile == Profile.LOCAL:
            if self.needs_detail() and len(self.preview) > WIDTH_LIMIT-3:
                return "Point limit · Tap a sample"
            return "Try a sample or less width"
        if self.needs_detail() and len(self.preview) > WIDTH_LIMIT-2:
            return "Point limit · Try Pressure"
        return "Try a smaller width"

    def has_detail(self) -> Bool:
        return self.borrowed or self.profile == Profile.BOTH or self.profile == Profile.LOCAL

    def needs_detail(self) -> Bool:
        # The grip itself needs a sample. A two-point taper needs a body.
        return ((self.profile == Profile.BOTH and not self.interior)
                or (self.profile == Profile.LOCAL and self.center != Float64(Int(self.center))))

    def uses_detail(self) -> Bool:
        return self.detail or self.needs_detail()

    def action(mut self, id: Int, x: Float32, author: List[InkVertex], stamp: WidthStamp):
        var previous = self.profile
        var borrowed = self.borrowed
        if FIRST <= id <= FIRST+Profile.BOTH.value:
            self.profile = Profile(id-FIRST)
            self.borrowed = False
        elif id == LOCAL and self.distinct:
            self.profile = Profile.LOCAL
            self.borrowed = False
        elif (id == RECALL or id == REVERSE) and self.distinct and (self.number or stamp.ready()):
            self.profile = Profile.PRESSURE
            self.borrowed = True
            self.reverse = id == REVERSE
        elif id == DETAIL and self.has_detail() and not self.needs_detail():
            self.detail = not self.detail
        elif id == REACH and x >= 0 and x <= 1:
            self.reach = 1+Int(x*99+0.5)
        elif id == SCALE and x >= 0 and x <= 1:
            self.percent = 25+Int(x*375+0.5)
        elif id == TIP and x >= 0 and x <= 1:
            self.tip = 1+Int(x*99+0.5)
        else:
            return
        if not self.borrowed:
            self.number = 0
        if previous != self.profile or borrowed != self.borrowed:
            self.detail = False
        self.changed = False
        self.splits = List[WidthSplit]()
        ref source = self.baseline if len(self.baseline) else author
        try:
            if self.borrowed:
                ref active = self.recalled if self.number else stamp
                if self.detail:
                    self.edit.widths = active.detailed(source,self.percent,self.reverse,self.splits)
                else:
                    self.edit.widths = active.fit(source,self.percent,self.reverse)
            elif self.uses_detail():
                self.edit.widths = detailed_widths(source,self.profile,self.percent,self.tip,
                                                  self.center,self.reach,self.splits)
            else:
                self.edit.widths = profile_widths(source,self.profile,self.percent,self.tip,Int(self.center),self.reach)
            if len(self.splits):
                self.preview = refine_widths(source,self.edit.widths,self.splits)
                self.changed = True
            else:
                if len(self.preview) != len(source):
                    self.preview = source.copy()
                for i in range(len(source)):
                    self.preview[i].width = self.edit.widths[i]
                    self.changed = self.changed or self.preview[i].width != source[i].width
            self.available = True
        except:
            self.available = False
            self.preview = source.copy()
            self.splits = List[WidthSplit]()

    def grips(self, source: List[InkVertex], scale: Float64) -> WidthGrips:
        var i = Int(self.center)
        return WidthGrips(source,i,scale,self.center-Float64(i))

    def point(mut self, x: Float64, y: Float64, scale: Float64, id: Int, stylus: Bool,
              begin: Bool, end: Bool, cancel: Bool, author: List[InkVertex], stamp: WidthStamp) -> Bool:
        if self.profile != Profile.LOCAL:
            return False
        var changed = False
        if begin:
            if self.drag:
                if not stylus or self.drag.value().stylus:
                    return False
                self.center = self.drag.value().center
                self.percent = self.drag.value().percent
                self.drag = None
                self.action(LOCAL,0,author,stamp)
                changed = True
            ref source = self.baseline if len(self.baseline) else author
            var grips = self.grips(source,scale)
            var focus = ink_at(source,self.center)
            var side = grips.hit((x-focus.x)*scale,(y-focus.y)*scale,self.percent)
            var prior = self.center
            if not side:
                var best = pick_width(source,x,y,scale)
                if best < 0:
                    return changed
                if best != self.center:
                    self.center = best
                    self.action(LOCAL,0,author,stamp)
                    changed = True
                    grips = self.grips(source,scale)
            self.drag = WidthDrag(id,stylus,prior,self.percent,side,x,y,grips)
        if not self.drag:
            return False
        var drag = self.drag.value()
        if drag.pointer != id or drag.stylus != stylus:
            return False
        if end or cancel:
            self.drag = None
        if cancel:
            self.center = drag.center
            self.percent = drag.percent
            self.action(LOCAL,0,author,stamp)
            return True
        var dx = (x-drag.x)*scale
        var dy = (y-drag.y)*scale
        var target = (drag.grips.adjust(drag.percent,drag.side,dx,dy) if drag.side
                      else drag.grips.pull(drag.percent,dx,dy))
        if target != self.percent:
            self.percent = target
            self.action(LOCAL,0,author,stamp)
            changed = True
        return changed

    def overlay(self, x: Float32, y: Float32, scale: Float32, author: List[InkVertex]):
        if self.library:
            return
        if self.trimming:
            self.trimming.value().overlay(x,y,scale)
            return
        if self.profile != Profile.LOCAL:
            return
        ref source = self.baseline if len(self.baseline) else author
        var focus = ink_at(source,self.center)
        var cx = x+scale*Float32(focus.x)
        var cy = y+scale*Float32(focus.y)
        var grips = self.grips(source,Float64(scale))
        var reach = Float32(grips.reach(self.percent))
        for j in range(2):
            var side = Float32(2*j-1)
            var dx = side*Float32(grips.nx)
            var dy = side*Float32(grips.ny)
            var gx = cx+dx*reach
            var gy = cy+dy*reach
            h.line(cx+dx*10,cy+dy*10,gx,gy,3,0xFFFFFFFF)
            h.line(cx+dx*10,cy+dy*10,gx,gy,1,0x225DD8FF)
            h.ellipse(gx-8,gy-8,16,16,0xFFFFFFFF)
            h.ellipse(gx-6,gy-6,12,12,0x225DD8FF)
        h.stroke_ellipse(cx-9,cy-9,18,18,5,0xFFFFFFFF)
        h.stroke_ellipse(cx-9,cy-9,18,18,2,0x225DD8FF)

    def controls(mut self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32, writable: Bool, saved: Bool):
        if self.library:
            self.library.value().controls(x,bottom,rail,chrome,panel,paper,accent)
            return
        if self.trimming:
            self.trimming.value().controls(x,bottom,rail,chrome,panel,paper,accent,writable,CANCEL,APPLY)
            return
        var step = (rail+4)/6
        var narrow = step < 86
        var taper = self.profile.value >= Profile.GROW.value
        var y = bottom-96 if taper else bottom-46
        var split = rail < 610
        var rise = 106 if split else 56
        self.inset = bottom-y+Float32(rise)
        h.rect(x-8,y-Float32(rise),rail+16,bottom-y+Float32(rise+8),12,chrome)
        var group = (rail+4)/Float32(4 if split else 7)
        var first = max(group,Float32(88))
        var next = (group*4-first)/3
        var font = Float32(12 if next < 90 else 14)
        h.button(CAPTURE,x,y-50,first-4,44,"Copy width","",h.STYLE_TOOL,panel,paper,font)
        h.control_state(CAPTURE,self.distinct and self.available,False)
        for j in range(2):
            var active = self.borrowed and self.reverse == (j == 1)
            var key = Int32(RECALL if j == 0 else REVERSE)
            var label = String("Reverse" if j else "Recall")
            if not j and self.number:
                label = String("Profile ",self.number)
            h.button(key,x+first+next*Float32(j),y-50,next-4,44,label,"",
                     h.STYLE_TOOL,accent if active else panel,chrome if active else paper,font)
            h.control_state(key,self.distinct and (saved or self.number),active)
        h.button(profiles.SHOW,x+first+next*2,y-50,next-4,44,"Profiles","",h.STYLE_TOOL,panel,paper,font)
        h.control_state(profiles.SHOW,self.distinct and self.available and not self.drag,False)
        var left = x if split else x+4*group
        var top = y-100 if split else y-50
        if split:
            group = (rail+4)/3
        var plain = not len(self.baseline) and not self.changed and not self.borrowed
        if self.has_detail():
            var active_detail = self.uses_detail()
            h.button(DETAIL,left,top,group-4,44,"Detail","",h.STYLE_TOOL,
                     accent if active_detail else panel,chrome if active_detail else paper,14)
            h.control_state(DETAIL,not self.needs_detail(),active_detail)
        else:
            h.button(tr.SHOW,left,top,group-4,44,"Trim","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(tr.SHOW,plain and self.distinct,False)
        h.button(WARP,left+group,top,group-4,44,"Warp","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(WARP,plain,False)
        h.button(REDUCE,left+2*group,top,group-4,44,"Simplify","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(REDUCE,plain and len(self.preview) > 3,False)
        for i in range(6):
            var profile = Profile(i)
            var name = String("Pressure")
            var enabled = True
            if profile == Profile.PRESSURE and narrow:
                name = "Ink"
            elif profile == Profile.UNIFORM:
                name = "Flat" if narrow else "Uniform"
            elif profile == Profile.GROW:
                name = "Grow"
                enabled = self.distinct
            elif profile == Profile.FADE:
                name = "Fade"
                enabled = self.distinct
            elif profile == Profile.BOTH:
                name = "Both" if narrow else "Both tips"
                enabled = self.distinct
            elif profile == Profile.LOCAL:
                name = "Local"
                enabled = self.distinct
            var selected = not self.borrowed and profile == self.profile
            var id = Int32(LOCAL if profile == Profile.LOCAL else FIRST+i)
            h.button(id,x+step*Float32(i),y,step-4,44,name,"",h.STYLE_TOOL,
                     accent if selected else panel,chrome if selected else paper,14)
            h.control_state(id,enabled,selected)
        if self.profile == Profile.LOCAL:
            h.text(10,x,bottom-46,94,44,String("Reach ",self.reach,"%"),14,color=paper)
            h.slider(REACH,x+96,bottom-46,rail-96,44,"Width reach",Float32(self.reach-1)/99,accent,panel)
        elif taper:
            h.text(10,x,bottom-46,84,44,String("Tip ",self.tip,"%"),14,color=paper)
            h.slider(TIP,x+86,bottom-46,rail-86,44,"Tip thickness",Float32(self.tip-1)/99,accent,panel)
        var side = min(Float32(84),rail/5)
        h.button(CANCEL,x,bottom+8,side,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
        h.text(11,x+side+4,bottom+8,54,44,String(self.percent,"%"),14,align=h.ALIGN_CENTER,color=paper)
        h.slider(SCALE,x+side+62,bottom+8,rail-2*side-70,44,"Stroke width scale",
                 Float32(self.percent-25)/375,accent,panel)
        h.button(APPLY,x+rail-side,bottom+8,side,44,"To ink" if len(self.baseline) else "Apply","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(APPLY,not self.drag and self.available and (self.changed or len(self.baseline) > 0) and writable,False)
