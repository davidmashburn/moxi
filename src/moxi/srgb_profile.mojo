"""Recognize a narrow family of embedded sRGB display profiles.

ICC.1:2022 sections 7, 9 and 10.18. Check the RGB to D50 XYZ transform
itself, never the profile name. No conversion, LUTs or alternate intents.
"""


def _word(data: Span[UInt8, _], pos: Int) -> Int:
    return ((Int(data[pos]) << 24) | (Int(data[pos+1]) << 16)
            | (Int(data[pos+2]) << 8) | Int(data[pos+3]))


def _signature(data: Span[UInt8, _], pos: Int, name: String) -> Bool:
    var i = pos
    for b in name.as_bytes():
        if data[i] != b:
            return False
        i += 1
    return True


def _xyz(data: Span[UInt8, _], pos: Int, x: Int, y: Int, z: Int) -> Bool:
    return _word(data,pos) == x and _word(data,pos+4) == y and _word(data,pos+8) == z


def _curve(data: Span[UInt8, _], pos: Int, size: Int) -> Bool:
    # Types 3 and 4 can both encode the sRGB transfer function. For
    # type 4 both additive offsets must be zero. Values are s15Fixed16.
    if (size != 32 and size != 40) or not _signature(data,pos,"para"):
        return False
    if size == 32:
        if _word(data,pos+8) != 3 << 16:
            return False
    elif _word(data,pos+8) != 4 << 16 or _word(data,pos+32) or _word(data,pos+36):
        return False
    # gamma, 1/1.055, .055/1.055, 1/12.92, .04045
    return (_word(data,pos+12) == 157286 and _word(data,pos+16) == 62119
            and _word(data,pos+20) == 3417 and _word(data,pos+24) == 5072
            and _word(data,pos+28) == 2651)


def is_srgb_profile(data: Span[UInt8, _]) -> Bool:
    """Accept only the specified v4 matrix, curves and D50 white point."""
    comptime count = 9
    comptime start = 132+12*count
    if (len(data) < start or len(data)%4 or _word(data,0) != len(data)
            or data[8] != 4 or not _signature(data,12,"mntrRGB XYZ ")
            or not _signature(data,36,"acsp") or _word(data,64) > 3
            or not _xyz(data,68,63190,65536,54061) or _word(data,128) != count):
        return False
    var names = ["rXYZ","gXYZ","bXYZ","wtpt","rTRC","gTRC","bTRC","desc","cprt"]
    var seen = 0
    for i in range(count):
        var entry = 132+12*i
        var index = 0
        while index < count and not _signature(data,entry,names[index]):
            index += 1
        if index == count or seen & (1 << index):
            return False
        seen |= 1 << index
        var pos = _word(data,entry+4)
        var size = _word(data,entry+8)
        if pos < start or pos%4 or size < 8 or pos+size > len(data) or _word(data,pos+4):
            return False
        # Channels may share the same curve. No partial overlaps.
        for j in range(i):
            var other = _word(data,136+12*j)
            var n = _word(data,140+12*j)
            if pos < other+n and other < pos+size and (other != pos or n != size):
                return False
        if index < 4:
            if size != 20 or not _signature(data,pos,"XYZ "):
                return False
            # D50-adapted sRGB colorant columns and media white point.
            if index == 0 and not _xyz(data,pos+8,28578,14581,912):
                return False
            if index == 1 and not _xyz(data,pos+8,25241,46981,6362):
                return False
            if index == 2 and not _xyz(data,pos+8,9376,3972,46799):
                return False
            if index == 3 and not _xyz(data,pos+8,63190,65536,54061):
                return False
        elif index < 7:
            if not _curve(data,pos,size):
                return False
        elif not _signature(data,pos,"mluc"):
            return False
    return True
