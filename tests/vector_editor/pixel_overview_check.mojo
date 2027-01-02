"""Compare every overview channel to an independent straight-alpha box average."""
from moxi.pixel_overview import overview_step, TileOverview
from moxi.pixel_tiles import TILE_BYTES, TILE_SIDE
from std.time import perf_counter_ns


def compare(pixels: List[UInt8], step: Int, output: List[UInt8]):
    var n = TILE_SIDE//step
    assert len(output) == 4*n*n
    for row in range(n):
        for col in range(n):
            var dest = (row*n+col)*4
            var area = step*step
            for c in range(3):
                var mass = 0
                var value = 0
                for j in range(row*step,(row+1)*step):
                    for i in range(col*step,(col+1)*step):
                        var src = 4*(j*TILE_SIDE+i)
                        var alpha = Int(pixels[src+3])
                        mass += alpha
                        value += alpha*Int(pixels[src+c])
                assert Int(output[dest+3]) == (mass+area//2)//area
                assert Int(output[dest+c]) == ((value+mass//2)//mass if mass else 0)


def all_opacity_sums():
    # One 32×32 output tile fits every possible sum of four alpha bytes.
    var source = List[UInt8](length=TILE_BYTES,fill=0)
    var view = TileOverview(0.25)
    assert view.side*view.side >= 4*255+1
    for shift in range(4):
        for mass in range(4*255+1):
            var row = mass//view.side
            var col = mass%view.side
            for j in range(4):
                var index = 4*((2*row+j//2)*TILE_SIDE+2*col+j%2)
                var k = (j+shift)%4
                source[index] = UInt8(255 if k%2 else 0)
                source[index+1] = UInt8((mass*79+k*131)%256)
                source[index+2] = UInt8(255)
                source[index+3] = UInt8(min(255,max(0,mass-255*k)))
        view.reduce(source)
        compare(source,2,view.data)


def main():
    all_opacity_sums()
    var source = List[UInt8](length=TILE_BYTES,fill=255)
    assert overview_step(0.25001) == 1 and overview_step(6400) == 1
    assert overview_step(0.12501) == 2 and overview_step(0.001) == 64
    assert not len(TileOverview(1).data)
    var step = 2
    while step <= TILE_SIDE:
        var view = TileOverview(Float32(0.5)/Float32(step))
        var capacity = view.data.capacity()
        assert view.side == TILE_SIDE//step and capacity <= 4096
        for mode in range(4):
            for i in range(TILE_BYTES):
                if mode == 0:
                    source[i] = 255
                elif mode == 1:
                    source[i] = UInt8(0 if i%4 == 3 else 255)
                elif mode == 2:
                    source[i] = UInt8((i*79+i//5+i//93)%256)
                else:
                    source[i] = UInt8(255 if i < 4 else 0)
            view.reduce(source)
            compare(source,step,view.data)
            assert view.data.capacity() == capacity
        var start = perf_counter_ns()
        var total = 0
        for i in range(1024):
            source[i*4+3] = 255
            view.reduce(source)
            total += Int(view.data[0])
        assert total > 0
        print("1024 tiles at step",step,"upload bytes",len(view.data)*1024,
              "elapsed ms",Float64(perf_counter_ns()-start)/1e6)
        step *= 2
    print("Passed overview alpha, rounding, exact sample lattice, reuse and upload limits")
