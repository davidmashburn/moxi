"""Compare complete image tile streams on the same source and in alternating order.

Run with mojo run -D ASSERT=all -I src tests/vector_editor/pixel_prediction_bench.mojo
The benchmark permits an oversized baseline stream for comparison. The actual
placement envelope adds 15 bytes and must still fit in one journal record.
"""
from std.time import perf_counter_ns
from moxi.pixel_tiles import PixelPlane, TILE_SIDE, TILE_BYTES
from moxi_vector.pixel_runs import SnapshotWriter, write_tile, read_tiles


comptime WIDTH = 3840
comptime HEIGHT = 2160
comptime BUDGET = (WIDTH//64)*((HEIGHT+63)//64)*TILE_BYTES
comptime STREAM_LIMIT = 64*1024*1024
comptime BATCH = 8


def fixture(noise: Bool) raises -> PixelPlane:
    var source = PixelPlane(WIDTH,HEIGHT,BUDGET)
    var row = List[UInt32](length=TILE_SIDE,fill=0)
    var seed = 1
    for top in range(0,HEIGHT,TILE_SIDE):
        source.begin()
        for left in range(0,WIDTH,TILE_SIDE):
            for y in range(top,min(top+TILE_SIDE,HEIGHT)):
                for i in range(TILE_SIDE):
                    var x = i+left
                    if noise:
                        seed = (1664525*seed+1013904223) & 0xFFFFFFFF
                        row[i] = UInt32(seed | 255)
                    else:
                        var r = (x+y) & 255
                        var g = (x+2*y) & 255
                        var b = (x-y) & 255
                        row[i] = UInt32((r << 24) | (g << 16) | (b << 8) | 255)
                source.put_run(left,y,row,TILE_SIDE)
        source.install_initial()
    return source^


def encode(source: PixelPlane, keys: List[Int], compact: Bool) raises -> List[UInt8]:
    var data = List[UInt8]()
    if compact:
        var writer = SnapshotWriter()
        for key in keys:
            writer.write(source,key,data,STREAM_LIMIT)
    else:
        var colors = List[UInt32](length=TILE_SIDE,fill=0)
        for key in keys:
            if not write_tile(source,key,data,colors,STREAM_LIMIT,True,recovery=True,repeat_rows=True):
                raise Error("Empty benchmark tile")
    return data^


def decode(data: List[UInt8], count: Int) raises -> PixelPlane:
    var result = PixelPlane(WIDTH,HEIGHT,BUDGET)
    var cursor = 0
    for first in range(0,count,BATCH):
        result.begin()
        cursor = read_tiles(result,data,min(BATCH,count-first),cursor,recovery=True,snapshot=True)
        result.install_initial()
    assert cursor == len(data)
    return result^


def compare(source: PixelPlane, copy: PixelPlane, keys: List[Int]) raises:
    assert source.tile_count() == copy.tile_count()
    var row = List[UInt32](length=TILE_SIDE,fill=0)
    for key in keys:
        for i in range(TILE_SIDE):
            _ = source.stored_row(key,i,row)
            var _, equal = copy.compare_stored_row(key,i,row)
            assert equal


def measure(noise: Bool) raises:
    var source = fixture(noise)
    var keys = source.stored_keys()
    for trial in range(7):
        for step in range(2):
            var compact = (trial+step)%2 != 0
            var start = perf_counter_ns()
            var data = encode(source,keys,compact)
            var split = perf_counter_ns()
            var copy = decode(data,len(keys))
            var stop = perf_counter_ns()
            compare(source,copy,keys)
            print(Int(noise),trial,Int(compact),len(data),Int(split-start),Int(stop-split))


def main() raises:
    print("noise trial compact bytes write_ns read_ns")
    measure(False)
    measure(True)
