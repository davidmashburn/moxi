"""Compare fresh, repeated and shifted views of a dense bitmap layer."""
from std.memory import bitcast
from std.time import perf_counter_ns
from moxi.pixel_overview import TileOverview
from moxi.pixel_overview_cache import OverviewCache, OverviewOutput, OVERVIEW_BYTES
from moxi.pixel_tiles import PixelPlane, PixelTileSink, TileBounds, TILE_BYTES, TILE_SIDE
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_effects import LayerEffects, PixelEffects, PixelEffect, NEGATIVE
from moxi.pixel_mask import LayerMask


comptime COLUMNS = 36
comptime ROWS = 32
comptime VISIBLE = 32
comptime TILES = ROWS*VISIBLE


@fieldwise_init
struct Digest(OverviewOutput):
    var count: Int
    var total: UInt64

    def bitmap(mut self, bounds: TileBounds, data: List[UInt8], side: Int):
        assert len(data) == side*side*4 and len(data)%16 == 0
        self.count += 1
        # Read every byte on both paths. Include the location in the
        # checksum to help detect exchanged tiles.
        var value = SIMD[DType.uint32,4](0)
        for i in range(0,len(data),16):
            var sample = data.unsafe_ptr().unsafe_load[width=16](i)
            value += bitcast[DType.uint32,4](sample)
        var pos = 1+bounds.x//TILE_SIDE+COLUMNS*(bounds.y//TILE_SIDE)
        self.total += UInt64(value.reduce_add())*UInt64(pos)


@fieldwise_init
struct Direct(PixelTileSink):
    var image: TileOverview
    var target: Digest

    def tile(mut self, bounds: TileBounds, data: List[UInt8]):
        self.image.reduce(data)
        self.target.bitmap(bounds,self.image.data,self.image.side)


def source() raises -> PixelPlane:
    var plane = PixelPlane(COLUMNS*TILE_SIDE,ROWS*TILE_SIDE,2*COLUMNS*ROWS*TILE_BYTES)
    var row = List[UInt32](length=TILE_SIDE,fill=0)
    plane.begin()
    for x in range(0,plane.width,TILE_SIDE):
        for y in range(plane.height):
            for i in range(TILE_SIDE):
                row[i] = (UInt32((x+i)%256)<<24 | UInt32(y%256)<<16
                          | UInt32((x+i+y)%251)<<8 | UInt32(128+(x+i+y)%128))
            plane.put_run(x,y,row,TILE_SIDE)
    plane.install_initial()
    return plane^


def adjust(mut plane: PixelPlane) raises:
    var channel = PixelChannel(plane.width,plane.height,False)
    for x in range(0,plane.width,TILE_SIDE):
        for y in range(plane.height):
            channel.add(x,y,0xFF00FF00FF00FF00)
    plane.install_mask(LayerMask(ChannelRef(channel^)))
    var stack = PixelEffects()
    stack.append(PixelEffect(NEGATIVE,100))
    plane.install_effects(LayerEffects(stack))


def measure(mut plane: PixelPlane, scale: Float32, filtered: Bool) raises:
    for trial in range(11):
        var view = OverviewCache[Digest](Digest(0,0))
        for frame in range(3):
            var left = Float64((COLUMNS-VISIBLE)*TILE_SIDE if frame == 2 else 0)
            var right = left+Float64(VISIBLE*TILE_SIDE)
            var bottom = Float64(plane.height)
            var direct = Direct(TileOverview(scale),Digest(0,0))
            view.set_target(Digest(0,0))
            var uncached = 0
            var cached = 0
            # Alternate order, and drop the first trial from the report.
            for k in range(2):
                var start = perf_counter_ns()
                if (trial+k)%2 == 0:
                    plane.visit_tiles(direct,left,0,right,bottom,False)
                    uncached = Int(perf_counter_ns()-start)
                else:
                    var ok = view.draw(plane,scale,left,0,right,bottom)
                    cached = Int(perf_counter_ns()-start)
                    assert ok
            assert direct.target.count == TILES and view._visit.target.count == TILES
            assert direct.target.total == view._visit.target.total
            var capacity = min(TILES,OVERVIEW_BYTES//len(direct.image.data))
            var overlap = capacity//VISIBLE*(2*VISIBLE-COLUMNS)
            assert view.hits() == (0 if frame == 0 else capacity if frame == 1 else overlap)
            assert view.hits()+view.misses() == TILES
            assert view.payload_bytes() <= OVERVIEW_BYTES
            if trial:
                print(Int(filtered),scale,trial,frame,uncached,cached,view.hits(),
                      view.payload_bytes(),direct.target.total)


def main() raises:
    var plane = source()
    print("filtered scale trial frame direct_ns cache_ns hits bytes checksum")
    for filtered in range(2):
        if filtered:
            adjust(plane)
        measure(plane,0.25,Bool(filtered))
        measure(plane,0.125,Bool(filtered))
        measure(plane,0.0625,Bool(filtered))
