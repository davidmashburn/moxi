"""Airbrush impressions build inside the original opacity and selection."""
from moxi.pixel_brush import PixelBrush
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_flow import deposit
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_mask import LayerMask
from moxi.pixel_quick_mask import QuickMask
from moxi.pixel_texture import PixelTexture, GRAIN
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, MAX_SIDE


def buildup() raises:
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,16*TILE_BYTES)
    plane.begin(selection=PixelMarquee(63.5,0,68,90,False,False))
    var work = 0
    var tip = PixelBrush.start(12,0xCC449980,pencil=True)
    _ = tip.spray(plane,64,20,1,128,work)
    assert plane.sample(62,20) == 0
    assert plane.sample(63,20) == 0xCC449920
    assert plane.sample(64,20) == 0xCC449940
    assert plane.sample(68,20) == 0
    assert plane.payload_bytes() == 2*(TILE_BYTES+4096)
    _ = tip.spray(plane,64,20,1,128,work)
    assert plane.sample(64,20) == 0xCC449960
    for _ in range(16):
        _ = tip.spray(plane,64,20,1,128,work)
    assert plane.sample(63,20) == 0xCC449940
    assert plane.sample(64,20) == 0xCC449980
    assert plane.payload_bytes() == 2*(TILE_BYTES+4096)
    # No interpolated bridge between successive isolated impressions.
    _ = tip.spray(plane,64,65,0.5,128,work)
    assert not plane.sample(64,40) and not plane.sample(64,70)
    assert not plane.sample(64,20,False)
    assert plane.commit() and plane.undo() and not plane.sample(64,20)
    assert plane.redo() and plane.sample(64,20) == 0xCC449980
    plane.begin(alpha_locked=True)
    tip = PixelBrush.start(2,0xFFFFFFFF,pencil=True)
    _ = tip.spray(plane,64,20,1,255,work)
    assert plane.sample(64,20) == 0xFFFFFF80
    plane.cancel()
    plane.begin()
    tip = PixelBrush.start(2,0,erase=True,pencil=True)
    _ = tip.spray(plane,64,20,1,128,work)
    _ = tip.spray(plane,64,20,1,128,work)
    assert plane.sample(64,20) == 0xCC449920
    plane.cancel()
    assert plane.sample(64,20) == 0xCC449980


def masks() raises:
    var work = 0
    var q = QuickMask(PixelMarquee.all(),193,100)
    var brush = PixelBrush.start(9,128,pencil=True)
    q.begin(True)
    _ = brush.spray(q.plane,64,51,1,128,work)
    _ = brush.spray(q.plane,64,51,1,128,work)
    _ = q.refresh(0,0,193,100)
    assert q.overlay.pixels[4*(51*193+64)+3] == 80
    q.end()
    while not q.advance(1):
        pass
    assert q.selection().coverage(64,51) == 96
    assert q.undo() and not q.selection().coverage(64,51)
    assert q.redo()
    q.begin(False)
    _ = brush.spray(q.plane,64,51,1,128,work)
    q.end()
    assert q.advance(4)
    assert q.selection().coverage(64,51) == 72

    var plane = PixelPlane(65,1,4*TILE_BYTES)
    plane.install_mask(LayerMask(ChannelRef(PixelChannel(65,1,True))))
    plane.begin(selection=PixelMarquee(63.5,0,65,1,False,False))
    plane.begin_mask(False)
    for _ in range(16):
        _ = brush.spray(plane,64,0,1,128,work)
    var stroke = plane.seal_mask()
    assert not stroke.coverage(62,0,0)
    assert stroke.coverage(63,0,0) == 64 and stroke.coverage(64,0,0) == 128
    plane.cancel()
    assert not plane.payload_bytes()


def limits() raises:
    var brush = PixelBrush.start(11,255,pencil=True,texture=PixelTexture(GRAIN))
    var plane = PixelPlane(65,64,8*TILE_BYTES)
    plane.begin()
    var work = 0
    _ = brush.spray(plane,11,11,1,127,work)
    for x in range(7,15):
        var tip = brush.texture.apply(x,11,255)
        assert plane.sample(x,11) == UInt32((Int(tip)*127+127)//255)
    plane.cancel()
    for flow in [0,256,128]:
        plane.begin(available=TILE_BYTES)
        var failed = False
        try:
            _ = brush.spray(plane,11,11,1,flow,work)
        except:
            failed = True
        assert failed and not plane.payload_bytes() and not plane.sample(11,11)
    plane.begin(available=0,alpha_locked=True)
    _ = brush.spray(plane,11,11,1,50,work)
    assert not plane.commit()
    for cap in range(256):
        var v = UInt8(0)
        for _ in range(256):
            var next = deposit(v,255,1,UInt8(cap))
            assert v <= next <= UInt8(cap)
            v = next
        assert v == UInt8(cap)


def main() raises:
    buildup()
    masks()
    limits()
    print("Airbrush flow, opacity ceilings, locks, selection, masks, memory and undo passed")
