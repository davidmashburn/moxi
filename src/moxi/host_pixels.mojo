"""Place sparse pixel tiles with the shared bitmap command."""
from std.ffi import external_call
from .pixel_overview import TileOverview
from .pixel_overview_cache import OverviewOutput
from .pixel_tiles import PixelTileSink, TileBounds, TILE_SIDE


@fieldwise_init
struct BitmapPlacement(OverviewOutput):
    var x: Float32
    var y: Float32
    var scale: Float32
    var offset_x: Int
    var offset_y: Int
    var replace: Bool

    def bitmap(mut self, bounds: TileBounds, data: List[UInt8], side: Int):
        var left = self.x + Float32(self.offset_x+bounds.x)*self.scale
        var top = self.y + Float32(self.offset_y+bounds.y)*self.scale
        var right = self.x + Float32(self.offset_x+bounds.x+TILE_SIDE)*self.scale
        var bottom = self.y + Float32(self.offset_y+bounds.y+TILE_SIDE)*self.scale
        # Submit shared edges directly. Reconstructing the right edge from
        # a rounded width can give two tiles different coverage at a tie.
        if right <= left or bottom <= top:
            return
        external_call["moxi_host_bitmap_tile", NoneType](
            data.unsafe_ptr(),Int32(len(data)),Int32(side),Int32(side),
            left,top,right,bottom,Int32(self.replace),
        )


struct PixelPresenter(PixelTileSink):
    var _placement: BitmapPlacement
    var _overview: TileOverview

    def __init__(out self, x: Float32, y: Float32, scale: Float32,
                 offset_x: Int, offset_y: Int, replace: Bool):
        self._placement = BitmapPlacement(x,y,scale,offset_x,offset_y,replace)
        self._overview = TileOverview(scale)

    def tile(mut self, bounds: TileBounds, data: List[UInt8]):
        if self._overview.side < TILE_SIDE:
            self._overview.reduce(data)
            self._placement.bitmap(bounds,self._overview.data,self._overview.side)
        else:
            self._placement.bitmap(bounds,data,TILE_SIDE)
