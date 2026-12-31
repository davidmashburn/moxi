"""Check the retained mixer against the direct preview and its wire format."""
from std.sys import size_of
from moxi.pixel_mixer import MixRow, PixelMixer, MixerMatrix, MixerTable, LIMIT
from moxi.srgb import LinearSRGB, linear_srgb, srgb_byte
from moxi_vector.mixer_recipe import MIXER_BYTES, read_mixer, write_mixer


def reject(data: List[UInt8], start: Int):
    var at = start
    var failed = False
    try:
        _ = read_mixer(data,at)
    except:
        failed = True
    assert failed and at == start


def reference(row: MixRow, preserve: Bool, rgba: UInt32) -> UInt32:
    var r = linear_srgb(rgba >> 24)*Float64(row.red)
    var g = linear_srgb(rgba >> 16)*Float64(row.green)
    var b = linear_srgb(rgba >> 8)*Float64(row.blue)
    return UInt32(srgb_byte((r+g+b)/Float64(row.divisor(preserve))+1e-12))


def compare(spec: PixelMixer, light: LinearSRGB) raises:
    var preview = MixerTable(spec)
    var matrix = MixerMatrix(spec)
    assert matrix.apply(light,0xDEADBE00) == 0xDEADBE00
    for r in range(256):
        for g in range(256):
            var old = UInt32((r << 24) | (g << 16) | (((73*r+131*g)%256) << 8) | (1+r%255))
            var expected = ((reference(spec.red,spec.preserve,old) << 24)
                            | (reference(spec.green,spec.preserve,old) << 16)
                            | (reference(spec.blue,spec.preserve,old) << 8) | (old & 255))
            assert matrix.apply(light,old) == expected and preview.apply(old) == expected
            assert preview.apply(old & 0xFFFFFF00) == (expected & 0xFFFFFF00)


def main() raises:
    assert size_of[MixerMatrix]() == 9*size_of[Float64]()
    var light = LinearSRGB()
    var spec = PixelMixer()
    compare(spec,light)
    var data: List[UInt8] = [101]
    write_mixer(data,spec)
    var at = 1
    assert read_mixer(data,at) == spec and at == 1+MIXER_BYTES
    spec.red = MixRow(-LIMIT,LIMIT,1)
    spec.green = MixRow(-81,80,0)
    spec.blue = MixRow(100,-35,-65)
    compare(spec,light)
    spec.preserve = True
    compare(spec,light)
    var start = at
    write_mixer(data,spec)
    assert read_mixer(data,at) == spec and at == len(data) == start+MIXER_BYTES
    var prefix = List[UInt8]()
    for i in range(len(data)):
        if i >= start:
            reject(prefix,start)
        prefix.append(data[i])
    reject(data,-1)
    for i in range(10):
        var damaged = data.copy()
        damaged[start+2*i] = 2
        reject(damaged,start)
    spec.red.red = -LIMIT-1
    var failed = False
    try:
        write_mixer(data,spec)
    except:
        failed = True
    assert failed and len(data) == at
    failed = False
    try:
        _ = MixerMatrix(spec)
    except:
        failed = True
    assert failed
    for gain in range(101):
        var toe = PixelMixer()
        toe.red = MixRow(gain,100-gain,0)
        var matrix = MixerMatrix(toe)
        for a in range(11):
            for b in range(11):
                var expected = (a*gain+b*(100-gain)+50)//100
                assert Int(matrix.apply(light,UInt32((a << 24) | (b << 16) | 255)) >> 24) == expected
    print("Passed compact mixer, signed gains, 196608 RGB samples, ties, flags and truncation")
