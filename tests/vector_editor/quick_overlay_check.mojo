"""Compare live and incremental Quick Mask rendering with a full frozen preview."""
from moxi.pixel_brush import PixelBrush
from moxi.pixel_channel import LIMIT, PixelChannel
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_preview import MaskPreview
from moxi.pixel_quick_mask import QuickMask


def compare(mut q: QuickMask, x: Int, y: Int, right: Int, bottom: Int) raises:
    _ = q.refresh(x,y,right,bottom)
    var expected = MaskPreview()
    expected.prepare(q.selection(),x,y,right,bottom)
    while not expected.advance(100):
        pass
    assert expected.width == q.overlay.width and expected.height == q.overlay.height
    assert expected.pixels == q.overlay.pixels
    assert q.refresh(x,y,right,bottom) == 0


def test(invert: Bool) raises:
    var q = QuickMask(PixelMarquee(29,37,672,520,False,invert,3),711,541)
    while not q.advance(512):
        pass
    compare(q,0,0,711,541)
    compare(q,47,21,711,540)
    compare(q,0,0,512,512)
    var before = q.overlay.pixels.copy()
    q.begin(invert)
    var b = PixelBrush.start(9,160,hardness=30)
    b.draw(q.plane,96.5,96.5)
    assert q.refresh(0,0,512,512) == 64*64
    assert before != q.overlay.pixels
    assert q.overlay.pixels[(96*512+96)*4+3] == UInt8(48 if invert else 80)
    q.cancel_stroke()
    assert q.refresh(0,0,512,512) == 64*64 and before == q.overlay.pixels

    q.begin(invert)
    b.lift()
    b.draw(q.plane,64,64)
    b.draw(q.plane,710,540)
    _ = q.refresh(47,21,711,540)
    var live = q.overlay.pixels.copy()
    q.end()
    assert not q.advance(1)
    _ = q.refresh(0,0,700,532)
    _ = q.refresh(47,21,711,540)
    assert live == q.overlay.pixels
    while not q.advance(3):
        pass
    compare(q,47,21,711,540)
    assert live == q.overlay.pixels
    assert q.undo()
    compare(q,47,21,711,540)
    assert q.redo()
    compare(q,47,21,711,540)
    assert live == q.overlay.pixels
    compare(q,710,540,711,541)


def dense(inverted: Bool) raises:
    var data = PixelChannel(512,512,False)
    for y in range(512):
        for x in range(0,512,64):
            var row = List[UInt32]()
            for i in range(64):
                var a = (i+3*y+x)%256
                row.append(UInt32(a if x%128 else 255*(a%2)))
            data.add_alpha(x,y,row)
    var selection = PixelMarquee.from_channel(data^,0,0)
    selection.inverted = inverted
    var q = QuickMask(selection,512,512)
    compare(q,0,0,512,512)
    compare(q,1,3,512,512)
    q.begin(True)
    var b = PixelBrush.start(48,170)
    b.draw(q.plane,63,65)
    _ = q.refresh(1,3,512,512)
    q.end()
    while not q.advance(1):
        pass
    compare(q,1,3,512,512)
    assert q.undo()
    compare(q,1,3,512,512)


def sparse() raises:
    var q = QuickMask(PixelMarquee.all(),LIMIT,LIMIT)
    assert q.refresh(0,0,LIMIT,LIMIT) == 512*512
    assert len(q.overlay.pixels) == 1 << 20
    q.begin(True)
    var b = PixelBrush.start(1,255,pencil=True)
    b.draw(q.plane,1024.5,1024.5)
    assert q.refresh(0,0,LIMIT,LIMIT) == 1 and not q.overlay.pixels[3]
    b.lift()
    b.draw(q.plane,130.5,70.5)
    assert not q.refresh(0,0,LIMIT,LIMIT)
    q.end()
    while not q.advance(1):
        pass
    compare(q,0,0,LIMIT,LIMIT)
    compare(q,100,62,190,132)
    assert q.undo()
    compare(q,100,62,190,132)


def main() raises:
    test(False)
    test(True)
    dense(False)
    dense(True)
    sparse()
    print("Live selection overlay, dirty tiles, viewport changes, inversion, cancellation and history passed")
