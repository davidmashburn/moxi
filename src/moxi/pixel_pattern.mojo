"""A small reusable RGBA8 sample for connected fills and brush textures."""
from std.math import ceil, floor
from std.memory import ArcPointer
from .pixel_marquee import PixelMarquee
from .pixel_tiles import PixelPlane


comptime MAX_PATTERN_SIDE = 256


struct _Sample(Movable):
    var width: Int
    var height: Int
    var colors: List[UInt32]

    def __init__(out self, plane: PixelPlane, box: PixelMarquee) raises:
        if (not box.can_crop() or box.channel.active() or box.lasso.count() or box.ellipse or box.feather
                or not (0.0 <= box.left < box.right <= Float64(plane.width))
                or not (0.0 <= box.top < box.bottom <= Float64(plane.height))):
            raise Error("Select a plain rectangle inside the pixel layer")
        var left = Int(floor(box.left))
        var top = Int(floor(box.top))
        self.width = Int(ceil(box.right))-left
        self.height = Int(ceil(box.bottom))-top
        if max(self.width,self.height) > MAX_PATTERN_SIDE:
            raise Error(String("Select at most ",MAX_PATTERN_SIDE," × ",MAX_PATTERN_SIDE," pixels"))
        self.colors = List[UInt32](capacity=self.width*self.height)
        var visible = False
        for y in range(top,top+self.height):
            for x in range(left,left+self.width):
                var pixel = plane.sample(x,y,False)
                self.colors.append(pixel)
                visible = visible or Bool(pixel & 255)
        if not visible:
            raise Error("Select some painted pixels")


struct PixelPattern(ImplicitlyCopyable):
    """Copies retain only the frozen sample. An empty pattern uses solid ink."""
    var _data: Optional[ArcPointer[_Sample]]

    def __init__(out self):
        self._data = None

    def __init__(out self, plane: PixelPlane, box: PixelMarquee) raises:
        self._data = Optional(ArcPointer(_Sample(plane,box)))

    def active(self) -> Bool:
        return Bool(self._data)

    def width(self) -> Int:
        return self._data.value()[].width if self._data else 0

    def height(self) -> Int:
        return self._data.value()[].height if self._data else 0

    def sample(self, x: Int, y: Int) -> UInt32:
        """Repeat on the destination layer grid, independent of the seed."""
        if not self._data:
            return 0
        ref data = self._data.value()[]
        return data.colors[(y%data.height)*data.width+x%data.width]
