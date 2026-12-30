"""Place sparse pixel tiles with the shared bitmap command."""
from . import app_host as h
from .pixel_tiles import PixelTileSink, TileBounds, TILE_SIDE


@fieldwise_init
struct PixelPresenter(PixelTileSink):
    var x: Float32
    var y: Float32
    var scale: Float32

    def tile(mut self, bounds: TileBounds, data: List[UInt8]):
        var left = self.x + Float32(bounds.x)*self.scale
        var top = self.y + Float32(bounds.y)*self.scale
        var right = self.x + Float32(bounds.x+TILE_SIDE)*self.scale
        var bottom = self.y + Float32(bounds.y+TILE_SIDE)*self.scale
        h.bitmap_bytes(data,TILE_SIDE,TILE_SIDE,left,top,right-left,bottom-top)
