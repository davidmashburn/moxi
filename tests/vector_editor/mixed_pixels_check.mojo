"""Measure a pixel layer between two vector layers, without a window or GPU."""
from std.sys import argv
from std.time import perf_counter_ns
from moxi.pixel_tiles import PixelPlane, MAX_SIDE, TILE_BYTES, TILE_SIDE, PixelTileSink, TileBounds
from moxi.pixel_brush import PixelBrush
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_mask import LayerMask
from moxi.pixel_effects import PixelEffects, PixelEffect, LayerEffects, NEGATIVE, EXPOSURE
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, Mark, LayerStyle
import pixel_wire


@fieldwise_init
struct Samples(PixelTileSink):
    var count: Int
    var center: UInt32
    var box: TileBounds

    def tile(mut self, bounds: TileBounds, data: List[UInt8]):
        self.count += 1
        self.box = bounds
        comptime offset = 4*(TILE_SIDE//2)*(TILE_SIDE+1)
        self.center = 0
        for i in range(4):
            self.center = (self.center << 8) | UInt32(data[offset+i])


def marks(mut book: Studio, n: Int, layer: Int):
    for i in range(n):
        var points = List[InkVertex]()
        points.append(InkVertex(Float64(i),30,4))
        book.append_mark(Mark(points^,0x123456FF,layer))


def image(side: Int, budget: Int) raises -> PixelPlane:
    """Synthetic opaque gradients with varying mask weights and two live effects."""
    var plane = PixelPlane(side,side,budget)
    var mask = PixelChannel(side,side,False)
    var row = List[UInt32](length=TILE_SIDE,fill=0)
    for top in range(0,side,TILE_SIDE):
        plane.begin()
        for x in range(0,side,TILE_SIDE):
            for y in range(top,top+TILE_SIDE):
                for i in range(TILE_SIDE):
                    var u = x+i
                    row[i] = UInt32((u*7%256)<<24 | (y*5%256)<<16 | ((u+y)%256)<<8 | 255)
                plane.put_run(x,y,row,TILE_SIDE)
                # Full soft coverage would exceed the 4 MiB mask allowance.
                # One quarter of the tiles use byte weights, the rest use bits.
                var soft = (x//TILE_SIDE+top//TILE_SIDE)%4 == 0
                for i in range(TILE_SIDE):
                    row[i] = UInt32(64+(x+i+y)%192) if soft else UInt32(255)
                mask.add_alpha(x,y,row)
        plane.install_initial()
    plane.install_mask(LayerMask(ChannelRef(mask^)))
    var stack = PixelEffects()
    stack.append(PixelEffect(NEGATIVE,100))
    stack.append(PixelEffect(EXPOSURE,-25))
    plane.install_effects(LayerEffects(stack))
    return plane^


def show(mut plane: PixelPlane, mut sink: Samples, expected: Int, x: Int, y: Int) raises:
    if not plane.visit_updates(sink,0,0,MAX_SIDE,MAX_SIDE) or sink.count != expected:
        raise Error("Expected only the changed tile")
    comptime half = TILE_SIDE//2
    if (sink.box.x != x-half or sink.box.y != y-half
            or sink.box.right != x+half or sink.box.bottom != y+half):
        raise Error("Wrong damage rectangle")
    plane.presented()


def populate(mut book: Studio, n: Int, var plane: PixelPlane) raises:
    marks(book,n//2,0)
    book.place_pixels(plane^)
    if not book.change_layer(2,LayerStyle(True,False,100)):
        raise Error("Missing upper layer")
    marks(book,n//2,2)
    book.current_layer = 1


def check_layers(book: Studio, n: Int) raises:
    if (book.visible_count() != n or not book.is_pixel(1) or len(book.layers) != 3
            or len(book.layers[0].slots) != n//2 or len(book.layers[2].slots) != n//2):
        raise Error("Mixed layer stack changed")


def project(plane: PixelPlane, x: Int, y: Int, color: UInt32) raises -> UInt32:
    var row = List[UInt32](length=1,fill=color)
    plane.mask.project_span(x,y,1,row)
    return plane.effects.apply(row[0])


def run(n: Int, steps: Int, dense: Bool, measure: Bool) raises:
    var side = (3072 if measure else 256) if dense else MAX_SIDE
    var book = Studio()
    var seed = PixelPlane(side,side,book.pixel_budget)
    if dense:
        seed = image(side,book.pixel_budget)
    populate(book,n,seed.duplicate(book.pixel_budget))
    var initial = book.pixel_bytes()
    book.planes[0].presented()
    var records = List[List[UInt8]](capacity=steps)
    var sink = Samples(0,0,TileBounds(0,0,0,0))
    var bytes = 0
    var checksum = UInt64(0)
    var across = side//TILE_SIDE
    for i in range(steps):
        # A coprime stride visits distinct tiles even on the 48 x 48 image.
        var key = (i*(2539 if dense else 7103*across+2539))%(across*across)
        var x = key%across*TILE_SIDE+TILE_SIDE//2
        var y = key//across*TILE_SIDE+TILE_SIDE//2
        var old = book.planes[0].sample(x,y)
        var t = perf_counter_ns()
        book.begin_pixels(1)
        var brush = PixelBrush.start(32,0x2244AAFF,hardness=75)
        brush.draw(book.planes[0],Float64(x),Float64(y),0.75)
        show(book.planes[0],sink,3*i+1,x,y)
        var a = perf_counter_ns()
        var shown = sink.center
        var patch = pixel_wire.encode(book)
        var b = perf_counter_ns()
        if not book.commit_pixels():
            raise Error("Missing painted pixels")
        show(book.planes[0],sink,3*i+1,x,y)
        var c = perf_counter_ns()
        book.undo()
        show(book.planes[0],sink,3*i+2,x,y)
        var d = perf_counter_ns()
        var undone = sink.center
        book.redo()
        show(book.planes[0],sink,3*i+3,x,y)
        var e = perf_counter_ns()
        if (undone != project(book.planes[0],x,y,old) or sink.center != shown
                or shown != project(book.planes[0],x,y,0x2244AAFF)
                or book.planes[0].sample(x,y) != 0x2244AAFF):
            raise Error("Paint preview, undo or redo disagrees")
        checksum += UInt64(shown)
        bytes += len(patch)
        records.append(patch^)
        if measure:
            print("ns",i,a-t,b-a,c-b,d-c,e-d)
    check_layers(book,n)
    var retained = book.pixel_bytes()
    var expected = book.planes[0].duplicate(book.pixel_budget)
    # Rebuild both vector layers outside the timer. Replay only pixel patches
    # into the same size drawing without keeping two vector copies resident.
    book = Studio()
    populate(book,n,seed^)
    var start = perf_counter_ns()
    for i in range(len(records)):
        pixel_wire.decode(book,records[i].copy())
    var end = perf_counter_ns()
    check_layers(book,n)
    if book.pixel_bytes() != retained:
        raise Error("Recovery size changed")
    var left = List[UInt32](length=TILE_SIDE,fill=0)
    var right = List[UInt32](length=TILE_SIDE,fill=0)
    if book.planes[0].tile_count() != expected.tile_count():
        raise Error("Recovery lost tiles")
    for key in book.planes[0].stored_keys():
        for row in range(TILE_SIDE):
            _ = book.planes[0].stored_row(key,row,left)
            _ = expected.stored_row(key,row,right)
            if left != right:
                raise Error("Recovered pixels disagree")
    print("result",n,side,steps,initial,book.pixel_bytes(),bytes,sink.count*TILE_BYTES,checksum,end-start)


def main() raises:
    if len(argv()) == 1:
        run(256,12,False,False)
        run(256,12,True,False)
    elif len(argv()) == 2 and argv()[1] == "--small":
        run(256,512,False,True)
    elif len(argv()) == 2 and argv()[1] == "--million":
        run(1000000,512,False,True)
    elif len(argv()) == 2 and argv()[1] == "--dense":
        run(1000000,512,True,True)
    else:
        raise Error("Expected --small, --million or --dense")
