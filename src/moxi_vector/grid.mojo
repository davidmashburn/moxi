"""Visible page intersections for drawing tools. No document walk or cache."""
from std.math import ceil, floor, isfinite
from .ink import InkSample
from .visibility import InkBounds

comptime GRID_MIN = 4
comptime GRID_MAX = 256
comptime GRID_LINES = 256
comptime GRID_GAP = 12  # screen points between visible intersections


struct DrawingGrid(ImplicitlyCopyable):
    var spacing: Int
    var pitch: Int
    var first_x: Int
    var first_y: Int
    var columns: Int
    var rows: Int
    var scale: Float64

    def __init__(out self):
        self.spacing = 32
        self.pitch = 32
        self.first_x = 0
        self.first_y = 0
        self.columns = 0
        self.rows = 0
        self.scale = 1

    def fit(mut self, view: InkBounds, scale: Float64):
        self.columns = 0
        self.rows = 0
        if (not view.valid() or not (Float64(1e-6) <= scale <= 1e6)
                or not GRID_MIN <= self.spacing <= GRID_MAX
                or max(max(abs(view.x0),abs(view.x1)),max(abs(view.y0),abs(view.y1))) > 1e12):
            return
        self.scale = scale
        self.pitch = self.spacing
        var extent = max(view.x1-view.x0,view.y1-view.y0)
        while Float64(self.pitch)*scale < GRID_GAP or Float64(self.pitch*(GRID_LINES-1)) < extent:
            self.pitch *= 2
        var step = Float64(self.pitch)
        self.first_x = Int(ceil(view.x0/step))
        self.first_y = Int(ceil(view.y0/step))
        self.columns = Int(floor(view.x1/step))-self.first_x+1
        self.rows = Int(floor(view.y1/step))-self.first_y+1

    def snap(self, mut point: InkSample, radius: Float64) -> Bool:
        # Nearest dot, with exact half-cells tied toward positive coordinates.
        if (not self.columns or not self.rows or not point.valid() or not isfinite(radius)
                or radius < 0 or abs(point.x) > 1e12 or abs(point.y) > 1e12):
            return False
        var step = Float64(self.pitch)
        var i = Int(floor(point.x/step+0.5))
        var j = Int(floor(point.y/step+0.5))
        # A clipped neighbor can be closer than the last visible guide.
        i = min(self.first_x+self.columns-1,max(self.first_x,i))
        j = min(self.first_y+self.rows-1,max(self.first_y,j))
        var x = Float64(i*self.pitch)
        var y = Float64(j*self.pitch)
        var dx = (point.x-x)*self.scale
        var dy = (point.y-y)*self.scale
        if dx*dx+dy*dy > radius*radius:
            return False
        point.x = x
        point.y = y
        return True
