"""Straight source-over with whole-percent opacity, including overlap only."""
from moxi.compositing import BlendMode
from moxi.pixel_composite import PixelComposite


def reject(mode: BlendMode, opacity: Int) raises:
    try:
        _ = PixelComposite(mode,opacity)
    except:
        return
    raise Error("Invalid blend inputs were accepted")


def main() raises:
    reject(BlendMode(-1),100)
    reject(BlendMode(BlendMode.COUNT),100)
    reject(BlendMode.NORMAL,-50)
    reject(BlendMode.NORMAL,101)
    # In stable BlendMode order. The two inputs swap channel dominance.
    var opaque: List[UInt32] = [
        0xac1c61ff,0x390d47ff,0xc787d4ff,0x711aa9ff,0x541c61ff,0xac78baff,
        0xff87ffff,0x01004aff,0x6a46aeff,0x901a8eff,0x585c59ff,0x8f7a8dff,
        0xb65081ff,0x4779d7ff,0xd24287ff,0x2e5294ff]
    var partial: List[UInt32] = [
        0x675a86de,0x653256de,0xbc6692de,0xad3c6ede,0x673e62de,0xbb5a86de,
        0xc450a9de,0x5d283dde,0xaf3c6bde,0x6e3c79de,0xb14461de,0xb45c7ade,
        0x66608fde,0xb44063de,0x6b5f8ade,0xb6395ede]
    for i in range(BlendMode.COUNT):
        var mode = BlendMode(i)
        assert PixelComposite(mode,100).over(0x5478baff,0xac1c61ff) == opaque[i]
        assert PixelComposite(mode,64).over(0xd93355bb,0x1776a8cc) == partial[i]
        assert PixelComposite(mode,100).over(0x12345678,0xabcdef00) == 0x12345678
        assert PixelComposite(mode,0).over(0x12345678,0xabcdefff) == 0x12345678
        assert PixelComposite(mode,50).over(0x12345600,0xabcdefff) == 0xabcdef80
        for alpha in [0,1,64,128,254,255]:
            var base = UInt32(0x5478ba00) | UInt32(alpha)
            var expected = ((opaque[i] & 0xFFFFFF00) | UInt32(alpha)) if alpha else base
            assert PixelComposite(mode,100).filter_rgb(base,0xac1c6100) == expected
            assert PixelComposite(mode,0).filter_rgb(base,0xac1c61ff) == base
            var mix = PixelComposite(mode,37)
            var color = mix.over(0x5478baff,0xac1c61ff) & 0xFFFFFF00
            assert mix.filter_rgb(base,0xac1c6177) == ((color | UInt32(alpha)) if alpha else base)
    # A half-step rounds up. Blending identical input and output colors
    # with Multiply still darkens the pixel, without changing coverage.
    assert PixelComposite(BlendMode.NORMAL,50).filter_rgb(0x00010201,0x010203ff) == 0x01020301
    assert PixelComposite(BlendMode.MULTIPLY,50).filter_rgb(0x80808080,0x80808080) == 0x60606080
    # Branch boundaries and clipped non-separable modes.
    assert PixelComposite(BlendMode.COLOR_DODGE,100).over(0x00ffffff,0xff0000ff) == 0x00ffffff
    assert PixelComposite(BlendMode.COLOR_BURN,100).over(0x00ffffff,0xff0000ff) == 0x00ffffff
    assert PixelComposite(BlendMode.SOFT_LIGHT,100).over(0x0933feff,0xf7a456ff) == 0x1f45feff
    assert PixelComposite(BlendMode.HUE,100).over(0x0933feff,0xf7a456ff) == 0x683200ff
    assert PixelComposite(BlendMode.LUMINOSITY,100).over(0x0933feff,0xf7a456ff) == 0xa0b1ffff
    assert PixelComposite(BlendMode.SATURATION,100).over(0x121212ff,0x666666ff) == 0x121212ff
    assert PixelComposite(BlendMode.HUE,100).over(0x121212ff,0x666666ff) == 0x121212ff
    print("Passed pixel compositing across 16 blend modes")
