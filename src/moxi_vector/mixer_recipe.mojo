"""Nine signed mixer gains in row order and a luminosity flag."""
from moxi.pixel_levels import RED, BLUE
from moxi.pixel_mixer import PixelMixer, MixRow, LIMIT
from .wire import append_unsigned, read_unsigned


comptime MIXER_BYTES = 19


def write_mixer(mut data: List[UInt8], spec: PixelMixer) raises:
    if not spec.valid():
        raise Error("Invalid mixer gain")
    data.append(UInt8(spec.preserve))
    for i in range(RED,BLUE+1):
        var row = spec[i]
        append_unsigned(data,UInt64(row.red+LIMIT),2)
        append_unsigned(data,UInt64(row.green+LIMIT),2)
        append_unsigned(data,UInt64(row.blue+LIMIT),2)


def read_mixer(data: List[UInt8], mut at: Int) raises -> PixelMixer:
    if not 0 <= at <= len(data)-MIXER_BYTES or data[at] > 1:
        raise Error("Invalid mixer settings")
    var spec = PixelMixer()
    spec.preserve = data[at] == 1
    var p = at+1
    for i in range(RED,BLUE+1):
        spec[i] = MixRow(Int(read_unsigned(data,p,2))-LIMIT,
                         Int(read_unsigned(data,p+2,2))-LIMIT,
                         Int(read_unsigned(data,p+4,2))-LIMIT)
        p += 6
    if not spec.valid():
        raise Error("Invalid mixer gain")
    at = p
    return spec
