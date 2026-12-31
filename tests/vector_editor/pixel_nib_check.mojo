"""Check oriented pixel impressions against independent cell-center ellipses."""
from moxi.pixel_brush import PixelBrush
from moxi.pixel_nib import PixelNib
from moxi.pixel_tiles import PixelPlane, MAX_SIDE, TILE_BYTES
from moxi.pixel_texture import PixelTexture, DOTS


def crisp() raises:
    var brush = PixelBrush.start(25,255,pencil=True)
    var plane = PixelPlane(130,130,12*TILE_BYTES)
    var work = 0
    for nib in [PixelNib(1,0,0.4),PixelNib(0,1,0.4),PixelNib(0.6,0.8,0.4),PixelNib()]:
        plane.begin()
        var x,y = brush.dab(plane,64.1,64.2,1,nib,work)
        assert x == 64.5 and y == 64.5
        for j in range(-15,16):
            for i in range(-15,16):
                var a = (Float64(i)*nib.x+Float64(j)*nib.y)/12.5
                var b = (Float64(i)*nib.y-Float64(j)*nib.x)/(12.5*nib.aspect)
                var inside = a*a+b*b <= 1
                assert Bool(plane.sample(64+i,64+j)) == inside
        assert plane.commit() and plane.undo() and not plane.tile_count()


def shade() raises:
    var brush = PixelBrush.start(21,255,hardness=0)
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,12*TILE_BYTES)
    var nib = PixelNib(1,0,0.5)
    var work = 0
    plane.begin()
    _ = brush.dab(plane,64.5,64.5,1,nib,work)
    assert plane.sample(64,64) == 255
    assert plane.sample(70,64) == plane.sample(64,67)
    assert plane.sample(70,64) > plane.sample(72,64) > 0
    assert not plane.sample(64,70)
    plane.cancel()
    plane.begin()
    _ = brush.dab(plane,64.5,64.5,1,nib,work,128)
    _ = brush.dab(plane,64.5,64.5,1,nib,work,128)
    assert plane.sample(64,64) == 192
    assert not plane.sample(64,70)
    plane.cancel()
    brush = PixelBrush.start(20,255,pencil=True,texture=PixelTexture(DOTS))
    plane.begin()
    _ = brush.dab(plane,0,0,1,nib,work)
    for i in range(10):
        assert plane.sample(i,0) == UInt32(brush.texture.apply(i,0,255))
    assert not plane.sample(0,5)
    _ = brush.dab(plane,27,1,0,nib,work)
    assert plane.sample(27,1) == UInt32(brush.texture.apply(27,1,255))
    assert not plane.sample(26,1)
    plane.cancel()


def refused() raises:
    var plane = PixelPlane(64,64,4*TILE_BYTES)
    var brush = PixelBrush.start(10,255)
    for nib in [PixelNib(0,0),PixelNib(1,1),PixelNib(1,0,0.1),PixelNib(0,1,1.1)]:
        var work = 0
        plane.begin()
        _ = brush.dab(plane,20,20,1,PixelNib(),work)
        var failed = False
        try:
            _ = brush.dab(plane,40,20,1,nib,work)
        except:
            failed = True
        assert failed and not plane.payload_bytes() and not plane.sample(20,20)


    for limited in [True, False]:
        plane.begin(available=TILE_BYTES if limited else 4*TILE_BYTES)
        var work = 0
        if not limited:
            _ = brush.dab(plane,20,20,1,PixelNib(),work)
            work = 1 << 20
        var failed = False
        try:
            _ = brush.dab(plane,40,20,1,PixelNib(1,0,0.4),work,128)
        except:
            failed = True
        assert failed and not plane.payload_bytes()
        assert not plane.sample(20,20) and not plane.sample(40,20)


def main() raises:
    crisp()
    shade()
    refused()
    print("Elliptical dabs, angle, pressure, hardness, texture, flow, clipping and rollback passed")
