"""Exercise canonical binary and fractional layer masks and malformed frames."""
from moxi.pixel_channel import PixelChannel, ChannelRef, LIMIT
from moxi.pixel_mask import LayerMask
from moxi_vector.mask_runs import (
    MaskReader, MaskWriter, header, MASK_HEADER, MAX_FRAME, TILE_PREFIX, UNIT,
)
from moxi_vector.wire import read_unsigned as _unsigned


comptime BUDGET = 4 << 20


def encode(mask: LayerMask) raises -> List[UInt8]:
    var bytes = List[UInt8]()
    bytes.append(94)
    header(bytes,mask)
    var writer = MaskWriter(mask)
    while writer.pending():
        var n = len(bytes)
        var rejected = False
        try:
            writer.write(bytes,n+TILE_PREFIX)
        except:
            rejected = True
        assert rejected and len(bytes) == n
        writer.write(bytes,n+MAX_FRAME)
    return bytes^


def decode(data: List[UInt8], w: Int, h: Int, budget: Int = BUDGET) raises -> LayerMask:
    var reader = MaskReader(data,1,w,h,budget)
    var offset = 1+MASK_HEADER
    while reader.pending():
        offset = reader.read(data,offset)
    if offset != len(data):
        raise Error("Unexpected trailing bytes")
    return reader^.finish()


def reject(data: List[UInt8], w: Int, h: Int, budget: Int = BUDGET) raises:
    var failed = False
    try:
        _ = decode(data,w,h,budget)
    except:
        failed = True
    assert failed


def roundtrip(mask: LayerMask, w: Int, h: Int) raises -> List[UInt8]:
    var data = encode(mask)
    var reopened = decode(data,w,h,mask.payload_bytes())
    assert encode(reopened) == data
    assert reopened.enabled == mask.enabled and reopened.fits(w,h)
    assert reopened.payload_bytes() == mask.payload_bytes()
    if mask.payload_bytes():
        reject(data,w,h,mask.payload_bytes()-1)
    var before = mask.selection(0,0)
    var after = reopened.selection(0,0)
    for y in range(h):
        for x in range(w):
            assert before.coverage(x,y) == after.coverage(x,y)
    return data^


def mixed() raises:
    for base in [False,True]:
        var full = LayerMask(ChannelRef(PixelChannel(3,9,base)),not base)
        assert len(roundtrip(full,3,9)) == 1+MASK_HEADER
        var ch = PixelChannel(195,69,base)
        ch.add(192,68,7)
        var row = List[UInt32](length=64,fill=0)
        for y in range(64):
            for i in range(64):
                row[i] = UInt32((i*37+y*11)%256)
            assert ch.try_row(0,y,row)
            ch.add(64,y,0xF0A57F03EB6D1285)
            ch.add(128,y,~UInt64(0))
        row[0] = 5
        assert ch.try_row(128,68,row)
        var mask = LayerMask(ChannelRef(ch^),base)
        var data = roundtrip(mask,195,69)
        var opposite = roundtrip(mask.inverted(),195,69)
        assert opposite[2] == data[2] ^ 1
        opposite[2] = data[2]
        assert opposite == data
        var first = 1+MASK_HEADER
        assert _unsigned(data,first,4) == 0 and _unsigned(data,first+4,2) == 0x9000
        var second = first+MAX_FRAME
        assert _unsigned(data,second,4) == 1 and _unsigned(data,second+4,2) == UNIT
        var third = second+TILE_PREFIX+UNIT
        assert _unsigned(data,third,4) == 2 and _unsigned(data,third+4,2) == 8
        # A fractional tile and a binary tile both cross their new bounds.
        reject(data,194,69)
        reject(data,195,68)
        reject(data,191,69)
        var repeated = data.copy()
        repeated[second] = 0
        reject(repeated,195,69)
        repeated[second] = 3
        reject(repeated,195,69)
        var truncated = data.copy()
        _ = truncated.pop()
        reject(truncated,195,69)
        var invalid = data.copy()
        invalid[first+5] = 16
        reject(invalid,195,69)
        invalid = data.copy()
        invalid[third+TILE_PREFIX] = 2
        reject(invalid,195,69)
        invalid = data.copy()
        invalid[third+TILE_PREFIX] = 249
        invalid[third+TILE_PREFIX+6] = 255
        reject(invalid,195,69)
        # Replacing a literal frame by equal bytes must use run encoding.
        invalid = data.copy()
        for i in range(second+TILE_PREFIX,third):
            invalid[i] = 1
        reject(invalid,195,69)


def sparse() raises:
    var channel = PixelChannel(LIMIT,LIMIT,True)
    channel.add(LIMIT-64,LIMIT-1,UInt64(1) << 63)
    var mask = LayerMask(ChannelRef(channel^))
    var data = encode(mask)
    assert len(data) < 32
    var loaded = decode(data,LIMIT,LIMIT,UNIT)
    assert not loaded.channel.coverage(LIMIT-1,LIMIT-1,0)
    assert loaded.channel.coverage(LIMIT-2,LIMIT-1,0) == 255
    assert loaded.channel.coverage(7,7,0) == 255
    for i in range(1,1+MASK_HEADER):
        var broken = data.copy()
        broken[i] = 255
        reject(broken,LIMIT,LIMIT)
    var partial = List[UInt8]()
    for byte in data:
        reject(partial,LIMIT,LIMIT)
        partial.append(byte)
    partial.append(0)
    reject(partial,LIMIT,LIMIT)
    reject(data,LIMIT-1,LIMIT)
    reject(data,LIMIT,LIMIT-1)
    var reader = MaskReader(data,1,LIMIT,LIMIT,UNIT)
    var failed = False
    try:
        _ = reader.read(data,len(data))
    except:
        failed = True
    assert failed
    failed = False
    try:
        _ = reader.read(data,1+MASK_HEADER)
    except:
        failed = True
    assert failed
    failed = False
    try:
        _ = reader^.finish()
    except:
        failed = True
    assert failed


def harden() raises:
    var ch = PixelChannel(65,1,False)
    ch.add(64,0,2)
    assert not ch.units
    var row = List[UInt32](length=64,fill=0)
    row[2] = 50
    row[4] = 90
    ch.add_alpha(0,0,row)
    assert ch.units == 8
    ch.add(0,0,4)
    assert ch.units == 8
    ch.add(0,0,16)
    assert ch.units == 1
    ch.add_alpha(0,0,row)
    assert ch.units == 1
    row[6] = 30
    ch.add_alpha(0,0,row)
    assert ch.units == 8
    row[6] = 255
    ch.add_alpha(0,0,row)
    assert ch.units == 1
    var solid = LayerMask(ChannelRef(ch^))
    assert solid.channel.coverage(6,0,0) == 255
    _ = roundtrip(solid,65,1)


def dense() raises:
    var ch = PixelChannel(1024,1024,False)
    var row = List[UInt32](length=64,fill=60)
    for y in range(1024):
        for x in range(0,1024,64):
            ch.add_alpha(x,y,row)
    var mask = LayerMask(ChannelRef(ch^))
    assert mask.payload_bytes() == 1 << 20
    assert len(roundtrip(mask,1024,1024)) < 20000


def main() raises:
    harden()
    dense()
    mixed()
    sparse()
    print("Canonical layer masks, runs, raw fallback, sparse limits and malformed frames passed")
