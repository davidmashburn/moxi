"""Place sparse pixel tiles with the shared bitmap command."""
from std.ffi import external_call
from .pixel_tiles import PixelTileSink, TileBounds, TILE_SIDE


@fieldwise_init
struct PixelPresenter(PixelTileSink):
    var x: Float32
    var y: Float32
    var scale: Float32
    var offset_x: Int
    var offset_y: Int
    var replace: Bool

    def tile(mut self, bounds: TileBounds, data: List[UInt8]):
        var left = self.x + Float32(self.offset_x+bounds.x)*self.scale
        var top = self.y + Float32(self.offset_y+bounds.y)*self.scale
        var right = self.x + Float32(self.offset_x+bounds.x+TILE_SIDE)*self.scale
        var bottom = self.y + Float32(self.offset_y+bounds.y+TILE_SIDE)*self.scale
        # Submit shared edges directly. Reconstructing the right edge from
        # a rounded width can give two tiles different coverage at a tie.
        if right > left and bottom > top:
            external_call["moxi_host_bitmap_tile", NoneType](
                data.unsafe_ptr(),Int32(len(data)),Int32(TILE_SIDE),Int32(TILE_SIDE),
                left,top,right,bottom,Int32(self.replace),
            )
