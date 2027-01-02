"""Color removal must recover the original picture over its paper color."""
from moxi.pixel_color_to_alpha import ColorToAlpha


def round_trip(source: UInt32, paper: UInt32, weight: Int) raises:
    var result = ColorToAlpha(paper).apply(source,weight)
    var alpha = Int(result & 255)
    assert alpha <= Int(source & 255)
    comptime for c in range(3):
        var shift = UInt32(8+8*c)
        var bg = Int((paper >> shift) & 255)
        var fg = Int((result >> shift) & 255)
        var before = Int((source >> shift) & 255)
        var expected = (before-bg)*Int(source & 255)+bg*255
        var actual = (fg-bg)*alpha+bg*255
        assert abs((actual+127)//255-(expected+127)//255) <= 1


def main() raises:
    var white = ColorToAlpha()
    assert white.valid()
    assert white.apply(0xFFFFFFFF,255) == 0xFFFFFF00
    assert white.apply(0x000000FF,255) == 0x000000FF
    assert white.apply(0x808080FF,255) == 0x0000007F
    assert white.apply(0x808080FF,128) == 0x555555BF
    assert white.apply(0xFF808080,255) == 0xFF000040
    assert white.apply(0xFEFEFE01,255) == 0xFEFEFE00
    assert white.apply(0x11223300,255) == 0x11223300
    assert white.apply(0x12345678,0) == 0x12345678
    assert ColorToAlpha(0).apply(0x408020FF,255) == 0x80FF4080
    assert ColorToAlpha(0x80A0C0FF).apply(0x607080FF,255) == 0x20100055
    var tuned = ColorToAlpha(0xFFFFFFFF,5,105)
    assert tuned.apply(0xFAFBFC80,255) == 0xFAFBFC00
    assert tuned.apply(0xFAFBFC80,128) == 0xFAFBFC40
    assert tuned.apply(0xC8FFFFFF,255) == 0x91FFFF80
    assert tuned.apply(0x96FFFFFF,255) == 0x96FFFFFF
    for i in range(256):
        var gray = UInt32(i)*0x01010100 | 255
        for weight in [1,127,128,254,255]:
            round_trip(gray,0,weight)
            round_trip(gray,0xFFFFFFFF,weight)
    var row = List[UInt32](length=257,fill=0)
    for paper in [white,ColorToAlpha(0)]:
        for distance in range(256):
            for alpha in [0,1,127,128,254,255]:
                var gray = UInt32(distance)*0x01010100 | UInt32(alpha)
                row[0] = gray
                var reference = paper.apply(gray,255)
                assert paper.apply_endpoint_row(row,1) == (gray != reference)
                assert row[0] == reference
                var expected = List[UInt32]()
                var changed = False
                for j in range(distance+1):
                    var raw = UInt32((distance << 24) | (j << 16) | ((distance-j) << 8) | alpha)
                    if paper == white:
                        raw ^= 0xFFFFFF00
                    row[j] = raw
                    var result = paper.apply(raw,255)
                    expected.append(result)
                    changed = changed or result != raw
                row[distance+1] = 0xAABBCCFF
                assert paper.apply_endpoint_row(row,distance+1) == changed
                assert row[distance+1] == 0xAABBCCFF
                for j in range(distance+1):
                    assert row[j] == expected[j]
    var state = UInt32(12345)
    for i in range(10000):
        state = state*1664525+1013904223
        var paper = state
        state = state*1664525+1013904223
        round_trip(state,paper,i%256)
        round_trip(state | 255,paper,255)
    print("Color to alpha defaults, edge colors, coverage and thresholds passed")
