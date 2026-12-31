"""One symmetric pressure gesture on a pixel layer or its mask."""
from moxi.pixel_brush import PixelBrush
from moxi.pixel_tiles import PixelPlane, MAX_SIDE
from moxi.pixel_tone import OFF
from .symmetry import Mirror, BrushImage, MIN_SPOKES, MAX_SPOKES, MAX_TILT


struct PixelSymmetry(Movable):
    """Freeze the transforms on pointer down. Each tip has its own trail.

    Pass the pivot and every sample in layer coordinates. All tips use
    one open transaction, so intersections take maximum coverage and a
    failed sample rolls back the entire gesture.
    """
    var _images: List[BrushImage]
    var _tips: List[PixelBrush]

    def __init__(out self, brush: PixelBrush, mode: Mirror, cx: Float64,
                 cy: Float64, tilt: Int = 0) raises:
        if (mode.value < 1 or (mode.rotating() and not MIN_SPOKES <= mode.sectors() <= MAX_SPOKES)
                or not -MAX_TILT <= tilt <= MAX_TILT or (mode.rotating() and tilt != 0)
                or not (abs(cx) <= 2*MAX_SIDE and abs(cy) <= 2*MAX_SIDE)
                or brush.cloning or brush.tone.kind != OFF):
            raise Error("Invalid pixel symmetry")
        self._images = List[BrushImage](capacity=mode.count()-1)
        # Copy only tip settings. A reused brush may already have a cursor.
        var fresh = PixelBrush.start(brush.diameter,brush.color,brush.erase,brush.pencil,brush.hardness)
        self._tips = List[PixelBrush](length=mode.count(),fill=fresh)
        for i in range(1,mode.count()):
            self._images.append(mode.image(i,cx,cy,tilt))

    def draw(mut self, mut plane: PixelPlane, x: Float64, y: Float64,
             pressure: Float64 = 1) raises:
        var work = 0
        # Reflect the actual pencil center. Reflecting the raw input at
        # an integer boundary would put the copy one pixel too far over.
        var u,v = self._tips[0].draw_budgeted(plane,x,y,pressure,work)
        for i in range(len(self._images)):
            var m = self._images[i]
            _ = self._tips[i+1].draw_budgeted(plane,m.x(u,v),m.y(u,v),pressure,work)
