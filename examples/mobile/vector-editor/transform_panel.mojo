"""Preview transform and repeat copies. Drafting is read-only."""
from moxi import app_host as h
from moxi import tool_icons as icons
from moxi_vector.studio import Studio
from moxi_vector.visibility import InkBounds
from moxi_vector.bezier import BezierKind
from moxi_vector.radial_layout import RadialLayout, MIN_TOTAL, MAX_TOTAL, FULL_TURN
from moxi_vector.repeat_grid import Grid, GridFlip, Stagger, GRID_LIMIT, MIN_GAP, MAX_GAP
from moxi_vector.affine import Affine, WidthPolicy, Axes, Pivot
from moxi_vector.arrange import Alignment, span
import mirror_panel as mp
import along_panel as ap
from along import candidates, MAX_SELECTION
from transform import TransformLimits, measure_selection

comptime SHOW = 159
comptime ANGLE = 160
comptime SCALE = 161
comptime WIDTH = 162
comptime CANCEL = 163
comptime COPY = 164
comptime LEFT = 165
comptime RIGHT = 166
comptime HALF = 167
comptime DOUBLE = 168
comptime SINGLE = 170
comptime RADIAL = 171
comptime TOTAL = 172
comptime FEWER = 173
comptime MORE = 174
comptime GRID = 215
comptime FEWER_COLUMNS = 216
comptime MORE_COLUMNS = 217
comptime FEWER_ROWS = 218
comptime MORE_ROWS = 219
comptime COLUMN_GAP = 220
comptime ROW_GAP = 221
comptime STAGGER = 701
comptime FLIP_ROWS = 702
comptime FLIP_COLUMNS = 703
comptime SWEEP = 704
comptime DIRECTION = 705
comptime UPRIGHT = 706
comptime FULL_CIRCLE = 707
comptime RESET_RADIAL = 708
comptime APPLY = 251
comptime CENTER = 252
comptime STRETCH = 311
comptime SCALE_X = 312
comptime SCALE_Y = 313
comptime SHEAR = 314
comptime FLIP_X = 315
comptime FLIP_Y = 316
comptime SHEAR_AXIS = 317
comptime RESET_X = 318
comptime RESET_Y = 319
comptime RESET_SHEAR = 320
comptime EACH = 1440
comptime X_ANCHOR = EACH+1
comptime Y_ANCHOR = EACH+2
comptime RECALL = EACH+3
comptime AGAIN = EACH+4
comptime GHOST = UInt32(0x255EDCFF)
comptime PREVIEW_POINTS = 2048
comptime PREVIEW_MARKS = 128


@fieldwise_init
struct LastTransform(ImplicitlyCopyable):
    """Only the applied settings. Never keep a reference to the old artwork."""
    var replace: Bool
    var mode: Int
    var widths: Bool
    var custom: Bool
    var x: Float64
    var y: Float64
    var each: Bool
    var horizontal: Alignment
    var vertical: Alignment
    var degrees: Int
    var percent: Int
    var x_percent: Int
    var y_percent: Int
    var shear: Int
    var vertical_shear: Bool
    var axis: mp.Axis


struct TransformPanel(Movable):
    var fits_copy: Bool
    var along: Bool
    var slots: List[Int]
    var box: InkBounds
    var pivot_x: Float64
    var pivot_y: Float64
    var custom: Bool
    var each: Bool
    var local_x: Alignment
    var local_y: Alignment
    var boxes: List[InkBounds]
    var revision: UInt64
    var degrees: Int
    var percent: Int
    var x_percent: Int
    var y_percent: Int
    var shear: Int
    var vertical: Bool
    var widths: Bool
    var vertices: Int
    var mode: Int
    var grid: Grid
    var axis: mp.Axis
    var radial: RadialLayout
    var page_x: Float64
    var page_y: Float64
    var total: Int

    def __init__(out self, source: Studio, var slots: List[Int], width: Float64, height: Float64) raises:
        var extent = measure_selection(source,slots,TransformLimits.apply(),True)
        self.box = extent.box
        self.fits_copy = extent.fits_copy
        self.pivot_x = (self.box.x0+self.box.x1)/2
        self.pivot_y = (self.box.y0+self.box.y1)/2
        self.custom = False
        self.each = False
        self.local_x = Alignment.CENTER
        self.local_y = Alignment.CENTER
        # Keep slider updates independent of the total number of points.
        # For dense selections sample both ends and evenly spaced members.
        var samples = min(len(slots),PREVIEW_MARKS)
        self.boxes = List[InkBounds](capacity=samples)
        for i in range(samples):
            self.boxes.append(source.bounds(slots[i*(len(slots)-1)//max(1,samples-1)]))
        self.revision = source.revision
        self.degrees = 90
        self.percent = 100
        self.x_percent = 100
        self.y_percent = 100
        self.shear = 0
        self.vertical = False
        self.widths = True
        var vertices = 0
        if len(slots) <= PREVIEW_MARKS:
            for slot in slots:
                ref mark = source.marks[slot]
                vertices += source.curves[Int(mark.curve)].count() if mark.curve >= 0 else len(mark.points)
        self.vertices = vertices
        self.mode = SINGLE
        self.grid = Grid(3,2,20,20)
        self.page_x = width/2
        self.page_y = height/2
        self.radial = RadialLayout(self.page_x,self.page_y)
        self.axis = mp.Axis(self.box.x1,self.pivot_y,90)
        self.total = 8
        self.along = False
        if 2 <= len(slots) <= MAX_SELECTION:
            try:
                self.along = len(candidates(source,slots)) > 0
            except:
                pass
        self.slots = slots^

    def remember(self, replace: Bool) -> LastTransform:
        return LastTransform(replace,self.mode,self.widths,self.custom,self.pivot_x,self.pivot_y,
                             self.individual(),self.local_x,self.local_y,self.degrees,self.percent,
                             self.x_percent,self.y_percent,self.shear,self.vertical,self.axis)

    def recall(mut self, last: LastTransform):
        self.mode = last.mode
        if self.mode == mp.SHOW:
            self.axis = last.axis
            return
        self.widths = last.widths
        if self.mode == STRETCH:
            self.x_percent = last.x_percent
            self.y_percent = last.y_percent
            self.shear = last.shear
            self.vertical = last.vertical_shear
        else:
            self.degrees = last.degrees
            self.percent = last.percent
        # A picked point stays on the page. A relative pivot follows the new art.
        self.each = last.each
        if last.each:
            self.local_x = last.horizontal
            self.local_y = last.vertical
        else:
            self.custom = last.custom
            self.pivot_x = last.x if last.custom else (self.box.x0+self.box.x1)/2
            self.pivot_y = last.y if last.custom else (self.box.y0+self.box.y1)/2

    def editable(self) -> Bool:
        return self.mode == SINGLE or self.mode == STRETCH or self.mode == mp.SHOW

    def changed(self) -> Bool:
        if self.mode == RADIAL:
            return self.radial.usable(self.box)
        if self.mode == STRETCH:
            return self.x_percent != 100 or self.y_percent != 100 or self.shear != 0
        return self.mode != SINGLE or self.degrees != 0 or self.percent != 100

    def can_anchor(self) -> Bool:
        return self.mode == SINGLE or self.mode == STRETCH

    def individual(self) -> Bool:
        return self.each and self.can_anchor()

    def anchored(self) -> Bool:
        return self.local_x != Alignment.CENTER or self.local_y != Alignment.CENTER

    def anchor(self, box: InkBounds) -> Pivot:
        if not self.anchored():
            return Pivot.center(box)
        return Pivot(span(box,False).anchor(self.local_x),span(box,True).anchor(self.local_y))

    def pivots(self, source: Studio) -> List[Pivot]:
        if not self.individual():
            return List[Pivot]()
        var result = List[Pivot](capacity=len(self.slots))
        for slot in self.slots:
            result.append(self.anchor(source.bounds(slot)))
        return result^

    def panel_height(self) -> Int:
        return (142 if self.mode == SINGLE else 192)+(50 if self.can_anchor() else 0)

    def matrix(self) raises -> Affine:
        if self.mode == mp.SHOW:
            return self.axis.matrix()
        if self.mode == STRETCH:
            var axes = Axes(Float64(self.x_percent)/100,Float64(self.y_percent)/100,
                            Float64(self.shear),self.vertical)
            return Affine(0,1,self.pivot_x,self.pivot_y,
                          WidthPolicy.SCALE if self.widths else WidthPolicy.KEEP,axes=axes)
        return Affine(Float64(self.degrees), Float64(self.percent)/100,
            self.pivot_x,self.pivot_y,
            WidthPolicy.SCALE if self.widths else WidthPolicy.KEEP)

    def action(mut self, id: Int32, x: Float32):
        if id == RADIAL or id == SINGLE or id == GRID or id == STRETCH or id == mp.SHOW:
            if self.fits_copy or (id != RADIAL and id != GRID):
                self.mode = Int(id)
        elif self.mode == mp.SHOW:
            self.axis.action(Int(id),x,self.box,self.page_x,self.page_y)
        elif self.mode == GRID:
            if id == FEWER_COLUMNS and self.grid.columns > 1 and self.grid.total() > 2:
                self.grid.columns -= 1
                if self.grid.columns == 1:
                    self.grid.flip_columns = GridFlip.NONE
                    if self.grid.stagger == Stagger.COLUMNS:
                        self.grid.stagger = Stagger.STRAIGHT
            elif id == FEWER_ROWS and self.grid.rows > 1 and self.grid.total() > 2:
                self.grid.rows -= 1
                if self.grid.rows == 1:
                    self.grid.flip_rows = GridFlip.NONE
                    if self.grid.stagger == Stagger.ROWS:
                        self.grid.stagger = Stagger.STRAIGHT
            elif id == MORE_COLUMNS:
                self.grid.columns = min(GRID_LIMIT,self.grid.columns+1)
            elif id == MORE_ROWS:
                self.grid.rows = min(GRID_LIMIT,self.grid.rows+1)
            elif id == STAGGER:
                if self.grid.stagger == Stagger.STRAIGHT and self.grid.rows > 1:
                    self.grid.stagger = Stagger.ROWS
                elif self.grid.stagger != Stagger.COLUMNS and self.grid.columns > 1:
                    self.grid.stagger = Stagger.COLUMNS
                else:
                    self.grid.stagger = Stagger.STRAIGHT
            elif id == FLIP_ROWS and self.grid.rows > 1:
                self.grid.flip_rows = self.grid.flip_rows.next()
            elif id == FLIP_COLUMNS and self.grid.columns > 1:
                self.grid.flip_columns = self.grid.flip_columns.next()
            elif (id == COLUMN_GAP or id == ROW_GAP) and x >= 0 and x <= 1:
                var percent = MIN_GAP+Int(x*Float32(MAX_GAP-MIN_GAP)+0.5)
                if id == COLUMN_GAP:
                    self.grid.gap_x = percent
                else:
                    self.grid.gap_y = percent
        elif self.mode == RADIAL:
            if id == TOTAL and x >= 0 and x <= 1:
                self.total = MIN_TOTAL+Int(x*Float32(MAX_TOTAL-MIN_TOTAL)+0.5)
            elif id == FEWER:
                self.total = max(MIN_TOTAL, self.total-1)
            elif id == MORE:
                self.total = min(MAX_TOTAL, self.total+1)
            elif id == SWEEP and x >= 0 and x <= 1:
                self.radial.sweep = max(1,Int(x*Float32(FULL_TURN)+0.5))
            elif id == DIRECTION:
                self.radial.reverse = not self.radial.reverse
            elif id == UPRIGHT:
                self.radial.upright = not self.radial.upright
            elif id == RESET_RADIAL:
                self.radial.x = self.page_x
                self.radial.y = self.page_y
            elif id == FULL_CIRCLE:
                self.radial.sweep = FULL_TURN
        elif id == EACH and self.can_anchor():
            self.each = not self.each
        elif self.individual() and id == X_ANCHOR:
            self.local_x = ap.next_anchor(self.local_x)
        elif self.individual() and id == Y_ANCHOR:
            self.local_y = ap.next_anchor(self.local_y)
        elif self.individual() and id == CENTER:
            self.local_x = Alignment.CENTER
            self.local_y = Alignment.CENTER
        elif id == CENTER:
            self.pivot_x = (self.box.x0+self.box.x1)/2
            self.pivot_y = (self.box.y0+self.box.y1)/2
            self.custom = False
        elif id == WIDTH:
            self.widths = not self.widths
        elif self.mode == STRETCH:
            if id == FLIP_X:
                self.x_percent = -self.x_percent
            elif id == FLIP_Y:
                self.y_percent = -self.y_percent
            elif id == SHEAR_AXIS:
                self.vertical = not self.vertical
            elif id == RESET_X:
                self.x_percent = 100
            elif id == RESET_Y:
                self.y_percent = 100
            elif id == RESET_SHEAR:
                self.shear = 0
            elif x >= 0 and x <= 1:
                var percent = 25+Int(x*175+0.5)
                if id == SCALE_X:
                    self.x_percent = -percent if self.x_percent < 0 else percent
                elif id == SCALE_Y:
                    self.y_percent = -percent if self.y_percent < 0 else percent
                elif id == SHEAR:
                    self.shear = Int(x*120+0.5)-60
        elif id == ANGLE and x >= 0 and x <= 1:
            self.degrees = Int(x*360+0.5)-180
        elif id == SCALE and x >= 0 and x <= 1:
            self.percent = 25+Int(x*175+0.5)
        elif id == LEFT or id == RIGHT:
            self.degrees += 90 if id == RIGHT else -90
            if self.degrees > 180:
                self.degrees -= 360
            if self.degrees < -180:
                self.degrees += 360
        elif id == HALF:
            self.percent = max(25, (self.percent+1)//2)
        elif id == DOUBLE:
            self.percent = min(200, self.percent*2)

    def controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32, busy: Bool):
        var side = min(Float32(138), (rail-24)*0.28)
        if self.editable():
            side = (rail-16)/5
        var right = x+rail
        h.button(CANCEL,x,bottom+8,side,44,"Cancel","",h.STYLE_TOOL,panel,paper,15)
        if busy:
            h.text(10,x+side+12,bottom+8,rail-side-12,44,"Creating copies…",15,color=paper)
            return
        var y0 = bottom-Float32(self.panel_height())
        h.rect(x-8,y0-7,rail+16,bottom-y0+9,14,chrome)
        var modes = 6 if self.along else 5
        var tab = (rail+4)/Float32(modes)
        for i in range(modes):
            var mode = Int32(SINGLE if i == 0 else (STRETCH if i == 1 else (RADIAL if i == 2 else (GRID if i == 3 else (mp.SHOW if i == 4 else ap.SHOW)))))
            var chosen = self.mode == Int(mode)
            var first = "Rotate & scale" if tab >= 128 else "Rotate"
            h.button(mode,x+Float32(i)*tab,y0,tab-4,44,
                     first if i == 0 else ("Stretch" if i == 1 else ("Radial" if i == 2 else ("Grid" if i == 3 else ("Mirror" if i == 4 else "Along")))),"",h.STYLE_TOOL,
                     accent if chosen else panel,chrome if chosen else paper,15)
            h.control_state(mode,self.fits_copy or (mode != GRID and mode != RADIAL),chosen)
        h.button(COPY,right-side,bottom+8,side,44,"Copy","",h.STYLE_TOOL,accent,chrome,15)
        h.control_state(COPY,self.fits_copy and self.changed(),False)
        if self.mode == GRID:
            var step = (rail+4)/3
            var kind = self.grid.stagger
            var label = "Straight" if kind == Stagger.STRAIGHT else ("Brick rows" if kind == Stagger.ROWS else "Brick cols")
            var offset = kind != Stagger.STRAIGHT
            h.button(STAGGER,x,bottom-142,step-4,44,label,"",h.STYLE_TOOL,
                     accent if offset else panel,chrome if offset else paper,14)
            h.control_state(STAGGER,True,offset)
            for row in range(2):
                var cols = row == 0
                var flip = self.grid.flip_columns if cols else self.grid.flip_rows
                var active = flip != GridFlip.NONE
                var action = Int32(FLIP_COLUMNS if cols else FLIP_ROWS)
                var axis = "X" if flip == GridFlip.X else ("Y" if flip == GridFlip.Y else "XY")
                var title = String("Flip cols" if cols else "Flip rows")
                if active:
                    title = String("Cols " if cols else "Rows ",axis)
                h.button(action,x+step*Float32(2-row),bottom-142,step-4,44,title^,"",h.STYLE_TOOL,
                         accent if active else panel,chrome if active else paper,14)
                h.control_state(action,(self.grid.columns if cols else self.grid.rows) > 1,active)
                var y = bottom-92+50*Float32(row)
                var n = self.grid.columns if cols else self.grid.rows
                var gap = self.grid.gap_x if cols else self.grid.gap_y
                var less = Int32(FEWER_COLUMNS if cols else FEWER_ROWS)
                var more = Int32(MORE_COLUMNS if cols else MORE_ROWS)
                var name = " cols" if cols else " rows"
                h.text(Int32(10+row),x+1,y,58,44,String(n,name),14,weight=h.WEIGHT_BOLD,color=paper)
                h.button(less,x+58,y,44,44,"Fewer columns" if cols else "Fewer rows",
                         icons.DECREASE,h.STYLE_TOOL,panel,paper,15)
                h.button(more,x+106,y,44,44,"More columns" if cols else "More rows",
                         icons.INCREASE,h.STYLE_TOOL,panel,paper,15)
                h.control_state(less,n > 1 and self.grid.total() > 2,False)
                h.control_state(more,n < GRID_LIMIT,False)
                h.slider(Int32(COLUMN_GAP if cols else ROW_GAP),x+157,y,rail-213,44,
                         "Column gap in percent" if cols else "Row gap in percent",
                         Float32(gap-MIN_GAP)/Float32(MAX_GAP-MIN_GAP),accent,panel)
                h.text(Int32(12+row),right-54,y,54,44,String(gap,"%"),14,align=h.ALIGN_CENTER,color=paper)
            h.text(14,x+side+5,bottom+8,rail-2*side-10,44,String(self.grid.total()," total"),14,
                   align=h.ALIGN_CENTER,color=paper)
            return
        if self.mode == RADIAL:
            var step = (rail+4)/3
            var custom = self.radial.x != self.page_x or self.radial.y != self.page_y
            var ccw = self.radial.reverse
            var upright = self.radial.upright
            var sweep = self.radial.sweep
            h.button(RESET_RADIAL,x,bottom-142,step-4,44,"Page center","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(RESET_RADIAL,custom,False)
            h.button(DIRECTION,x+step,bottom-142,step-4,44,"CCW" if ccw else "Clockwise","",h.STYLE_TOOL,
                     accent if ccw else panel,chrome if ccw else paper,14)
            h.control_state(DIRECTION,True,ccw)
            h.button(UPRIGHT,x+2*step,bottom-142,step-4,44,"Upright" if upright else "Turn copies","",h.STYLE_TOOL,
                     accent if upright else panel,chrome if upright else paper,14)
            h.control_state(UPRIGHT,True,upright)
            h.text(12,x+2,bottom-92,70,44,String(sweep,"°"),15,weight=h.WEIGHT_BOLD,color=paper)
            h.slider(SWEEP,x+73,bottom-92,rail-176,44,"Radial sweep in degrees",
                     Float32(sweep)/Float32(FULL_TURN),accent,panel)
            h.button(FULL_CIRCLE,right-92,bottom-92,92,44,"Full circle","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(FULL_CIRCLE,sweep != FULL_TURN,False)
            var count_y = bottom-42
            h.text(10,x+2,count_y,70,44,String(self.total," total"),15,weight=h.WEIGHT_BOLD,color=paper)
            h.slider(TOTAL,x+73,count_y,rail-176,44,"Total including original",
                     Float32(self.total-MIN_TOTAL)/Float32(MAX_TOTAL-MIN_TOTAL),accent,panel)
            h.button(FEWER,right-92,count_y,44,44,"Fewer repeats",icons.DECREASE,h.STYLE_TOOL,panel,paper,15)
            h.button(MORE,right-44,count_y,44,44,"More repeats",icons.INCREASE,h.STYLE_TOOL,panel,paper,15)
            h.control_state(FEWER,self.total > MIN_TOTAL,False)
            h.control_state(MORE,self.total < MAX_TOTAL,False)
            var radius = self.radial.radius(self.box)
            var distance = String("R ",Int(radius+0.5)) if radius >= 1 or radius == 0 else String("R < 1")
            if not self.changed():
                distance = "Pick center"
            h.text(11,x+side+5,bottom+8,rail-2*side-10,44,distance^,14,align=h.ALIGN_CENTER,color=paper)
            return
        if self.mode == mp.SHOW:
            self.axis.controls(x,bottom,rail,side,chrome,panel,paper,accent)
            h.button(APPLY,x+3*(side+4),bottom+8,side,44,"Apply","",h.STYLE_TOOL,accent,chrome,15)
            return
        if self.can_anchor():
            var w = min(Float32(132),rail/3)
            h.button(EACH,x,y0+50,w,44,"Each object" if len(self.slots) > 1 else "Anchor","",h.STYLE_TOOL,
                     accent if self.each else panel,chrome if self.each else paper,14)
            h.control_state(EACH,True,self.each)
            if self.each:
                var step = (rail-w)/2
                ap.anchor_buttons(self.local_x,self.local_y,X_ANCHOR,Y_ANCHOR,x+w+4,y0+50,step,panel,paper)
            else:
                h.text(14,x+w+6,y0+50,rail-w-6,44,"One shared pivot" if len(self.slots) > 1 else "Tap to set pivot",14,align=h.ALIGN_CENTER,color=paper)
        if self.mode == STRETCH:
            self.stretch_controls(x,bottom,rail,chrome,panel,paper,accent)
        for row in range(2 if self.mode == SINGLE else 0):
            var rotation = row == 0
            var y = bottom-92+50*Float32(row)
            var label = String(self.degrees,"°") if rotation else String(self.percent,"%")
            h.text(Int32(10+row),x+2,y,58,44,label,16,weight=h.WEIGHT_BOLD,color=paper)
            var value = Float32(self.degrees+180)/360 if rotation else Float32(self.percent-25)/175
            h.slider(Int32(ANGLE if rotation else SCALE),x+61,y,rail-164,44,
                     "Rotation in degrees" if rotation else "Scale in percent",value,accent,panel)
            h.button(Int32(LEFT if rotation else HALF),right-92,y,44,44,
                     "Rotate left 90 degrees" if rotation else "½×",icons.ROTATE_LEFT if rotation else "",
                     h.STYLE_TOOL,panel,paper,15)
            h.button(Int32(RIGHT if rotation else DOUBLE),right-44,y,44,44,
                     "Rotate right 90 degrees" if rotation else "2×",icons.ROTATE_RIGHT if rotation else "",
                     h.STYLE_TOOL,panel,paper,15)
        var step = side+4
        h.button(CENTER,x+step,bottom+8,side,44,"Recenter" if side >= 78 else "Center","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(CENTER,self.anchored() if self.individual() else self.custom,False)
        var label = "Scale strokes" if self.widths else "Keep widths"
        if side < 100:
            label = "Scale" if self.widths else "Keep"
        h.button(WIDTH,x+2*step,bottom+8,side,44,label,"",h.STYLE_TOOL,
                 accent if self.widths else panel,chrome if self.widths else paper,14)
        h.control_state(WIDTH,True,self.widths)
        h.button(APPLY,x+3*step,bottom+8,side,44,"Apply","",h.STYLE_TOOL,accent,chrome,15)
        h.control_state(APPLY,self.changed(),False)


    def stretch_controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                         panel: UInt32, paper: UInt32, accent: UInt32):
        var right = x+rail
        for row in range(3):
            var y = bottom-142+50*Float32(row)
            var skew = row == 2
            var amount = self.shear if skew else (self.x_percent if row == 0 else self.y_percent)
            var value = Float32(amount+60)/120 if skew else Float32(abs(amount)-25)/175
            var active = self.vertical if skew else amount < 0
            var toggle = String("Flip X" if row == 0 else "Flip Y")
            if skew:
                toggle = "Slant Y" if self.vertical else "Slant X"
            var name = "Shear in degrees" if skew else ("X scale in percent" if row == 0 else "Y scale in percent")
            h.text(Int32(10+row),x,y,58,44,String(amount,"°" if skew else "%"),14,
                   weight=h.WEIGHT_BOLD,color=paper)
            h.slider(Int32(SCALE_X+row),x+58,y,rail-182,44,name,value,accent,panel)
            h.button(Int32(FLIP_X+row),right-118,y,70,44,toggle,"",h.STYLE_TOOL,
                     accent if active else panel,chrome if active else paper,14)
            h.control_state(Int32(FLIP_X+row),True,active)
            h.button(Int32(RESET_X+row),right-44,y,44,44,
                     "Reset shear" if skew else ("Reset X" if row == 0 else "Reset Y"),
                     icons.ROTATE_LEFT,h.STYLE_TOOL,panel,paper,14)
            h.control_state(Int32(RESET_X+row),amount != (0 if skew else 100),False)

    def overlay(self, source: Studio, x: Float32, y: Float32, zoom: Float32):
        if self.revision != source.revision:
            return
        var count = self.total-1 if self.mode == RADIAL else (self.grid.total()-1 if self.mode == GRID else 1)
        var detail = len(self.slots)*count <= PREVIEW_MARKS and self.vertices*count <= PREVIEW_POINTS
        if self.mode != GRID and not self.individual():
            var cx = x+zoom*Float32(self.radial.x if self.mode == RADIAL else self.pivot_x)
            var cy = y+zoom*Float32(self.radial.y if self.mode == RADIAL else self.pivot_y)
            if self.mode == mp.SHOW:
                cx = x+zoom*Float32(self.axis.x)
                cy = y+zoom*Float32(self.axis.y)
                self.axis.guide(x,y,zoom,2*zoom*Float32(self.page_x+self.page_y))
            h.ellipse(cx-5,cy-5,10,10,0xFFFFFFFF)
            h.ellipse(cx-3,cy-3,6,6,GHOST)
        try:
            for i in range(count):
                var t: Affine
                if self.mode == GRID:
                    t = self.grid.matrix(i+1,self.box)
                elif self.mode == RADIAL:
                    t = self.radial.matrix(i+1,self.total,self.box)
                else:
                    t = self.matrix()
                self.ghost(source,x,y,zoom,t,detail)
        except:
            return

    def ghost(self, source: Studio, x: Float32, y: Float32, zoom: Float32, matrix: Affine, detail: Bool) raises:
        var each = self.individual()
        if self.editable() or not detail:
            h.path_begin()
            for j in range(len(self.boxes) if each else 1):
                var box = self.boxes[j] if each else self.box
                var t = matrix.around(self.anchor(box)) if each else matrix
                for i in range(4):
                    var corner = t.point(box.x1 if i == 1 or i == 2 else box.x0,
                                         box.y1 if i >= 2 else box.y0)
                    var cx = x+zoom*Float32(corner.x)
                    var cy = y+zoom*Float32(corner.y)
                    if i == 0:
                        h.path_move(cx,cy)
                    else:
                        h.path_line(cx,cy)
                h.path_close()
                if each:
                    var px = x+zoom*Float32(t.pivot_x)
                    var py = y+zoom*Float32(t.pivot_y)
                    h.path_move(px-4,py)
                    h.path_line(px+4,py)
                    h.path_move(px,py-4)
                    h.path_line(px,py+4)
            h.path_paint(0,0,GHOST,1,0.75)
        if not detail:
            return
        # Trace centerlines and fill edges only. Keep the original paint visible.
        h.path_begin()
        for j in range(len(self.slots)):
            var slot = self.slots[j]
            var t = matrix.around(self.anchor(self.boxes[j])) if each else matrix
            ref mark = source.marks[slot]
            var d = source.offset(slot)
            if mark.curve >= 0:
                ref curve = source.curves[Int(mark.curve)]
                var p = t.point(curve._knots[0].x+d.x,curve._knots[0].y+d.y)
                h.path_move(x+zoom*Float32(p.x),y+zoom*Float32(p.y))
                for i in range(curve.segment_count()):
                    var a = curve._knots[i]
                    if i and curve._knots[i-1].loop:
                        h.path_close()
                        var start = t.point(a.x+d.x,a.y+d.y)
                        h.path_move(x+zoom*Float32(start.x),y+zoom*Float32(start.y))
                    var b = curve._knots[curve.next_index(i)]
                    var q = t.point(b.x+d.x,b.y+d.y)
                    if a.outgoing == BezierKind.CUBIC:
                        var u = t.point(a.out_x+d.x,a.out_y+d.y)
                        var v = t.point(b.in_x+d.x,b.in_y+d.y)
                        h.path_cubic(x+zoom*Float32(u.x),y+zoom*Float32(u.y),
                                     x+zoom*Float32(v.x),y+zoom*Float32(v.y),
                                     x+zoom*Float32(q.x),y+zoom*Float32(q.y))
                    else:
                        h.path_line(x+zoom*Float32(q.x),y+zoom*Float32(q.y))
                if curve.closed:
                    h.path_close()
            else:
                if len(mark.points) == 1:
                    var dot = mark.points[0]
                    var center = t.point(dot.x+d.x,dot.y+d.y)
                    var size = max(Float32(4),zoom*Float32(t.width(dot.width)))
                    h.stroke_ellipse(x+zoom*Float32(center.x)-size/2,y+zoom*Float32(center.y)-size/2,
                                     size,size,1.75,GHOST)
                    continue
                for i in range(len(mark.points)):
                    var v = mark.points[i]
                    var q = t.point(v.x+d.x,v.y+d.y)
                    if i:
                        h.path_line(x+zoom*Float32(q.x),y+zoom*Float32(q.y))
                    else:
                        h.path_move(x+zoom*Float32(q.x),y+zoom*Float32(q.y))
                if mark.filled:
                    h.path_close()
        h.path_paint(0,0,GHOST,2,0.95)
