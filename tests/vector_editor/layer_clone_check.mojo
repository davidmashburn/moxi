"""Cross-plane sampling moves no tile data and borrows no mutable source."""
from moxi.pixel_brush import PixelBrush
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_tiles import PixelPlane, MAX_SIDE, TILE_BYTES


def across(source: Int, target: Int) raises:
    var planes = List[PixelPlane]()
    for i in range(3):
        planes.append(PixelPlane(128+i,80,32*TILE_BYTES))
    planes[source].begin()
    planes[source].put(63,7,0x324578FF)
    planes[source].put(64,7,0x11223380)
    planes[source].put(65,7,0xABCDEF00)
    planes[source].put(66,7,0xFFFFFFFF)
    assert planes[source].commit()
    # Even an unrelated pending preview must never enter the destination.
    planes[source].begin()
    planes[source].put(63,7,0xFF0000FF)
    var before = planes[source].payload_bytes()
    var brush = PixelBrush.clone(1,128,0,-57)
    planes[target].begin(selection=PixelMarquee(63,64,66,65,False,False))
    brush.draw_from(planes,target,source,62.5,64.5)
    brush.draw_from(planes,target,source,68.5,64.5)
    brush.draw_from(planes,target,source,62.5,64.5)
    assert planes[target].sample(63,64) == 0x32457880
    assert planes[target].sample(64,64) == 0x11223340
    assert not planes[target].sample(65,64) and not planes[target].sample(66,64)
    assert planes[target].commit()
    assert planes[target].undo() and not planes[target].sample(64,64)
    assert planes[target].redo() and planes[target].sample(64,64) == 0x11223340
    assert planes[source].sample(63,7) == 0xFF0000FF
    assert before == planes[source].payload_bytes()
    planes[source].cancel()
    assert planes[source].sample(63,7) == 0x324578FF
    assert len(planes) == 3
    for i in range(3):
        assert planes[i].width == 128+i
    # A failed sample must restore the stack and release the transaction.
    planes[target].begin()
    brush = PixelBrush.clone(1,255,0,0)
    brush.draw_from(planes,target,source,63.5,7.5)
    assert planes[target].sample(63,7) == 0x324578FF
    var failed = False
    try:
        brush.draw_from(planes,target,source,Float64(MAX_SIDE)*17,0)
    except:
        failed = True
    assert failed and len(planes) == 3
    assert not planes[target].sample(63,7) and planes[source].sample(63,7) == 0x324578FF
    planes[target].begin()
    planes[target].cancel()


def sparse() raises:
    var planes = List[PixelPlane]()
    planes.append(PixelPlane(MAX_SIDE,MAX_SIDE,8*TILE_BYTES))
    planes.append(PixelPlane(32,32,8*TILE_BYTES))
    planes[0].begin()
    planes[0].put(MAX_SIDE-1,MAX_SIDE-1,0x1122CCFF)
    assert planes[0].commit()
    var brush = PixelBrush.clone(9,255,MAX_SIDE-11,MAX_SIDE-11)
    planes[1].begin()
    brush.draw_from(planes,1,0,10.5,10.5)
    assert planes[1].sample(10,10) == 0x1122CCFF
    assert not planes[1].sample(11,10)
    assert planes[1].commit()
    assert planes[0].tile_count() == 1 and planes[1].tile_count() == 1
    planes[1].begin()
    var failed = False
    try:
        brush.draw_from(planes,1,1,10.5,10.5)
    except:
        failed = True
    assert failed
    planes[1].begin(available=0)
    brush = PixelBrush.clone(1,255,MAX_SIDE-2,MAX_SIDE-2)
    failed = False
    try:
        brush.draw_from(planes,1,0,1.5,1.5)
    except:
        failed = True
    assert failed and len(planes) == 2
    assert planes[0].width == MAX_SIDE and planes[1].width == 32
    assert planes[1].sample(10,10) == 0x1122CCFF
    assert not planes[1].sample(1,1)


def main() raises:
    for source in range(3):
        for target in range(3):
            if source != target:
                across(source,target)
    sparse()
    print("Passed cross-layer Clone order, committed reads, transparency, sparse edge, cancellation and budget")
