"""Shared PNG chunk identifiers and CRC-32 lookup table."""
comptime IHDR = 0x49484452
comptime IDAT = 0x49444154
comptime IEND = 0x49454E44
comptime SRGB = 0x73524742


def crc_table() -> List[UInt32]:
    var table = List[UInt32](length=256,fill=0)
    for i in range(256):
        var x = UInt32(i)
        for _ in range(8):
            x = (x >> 1) ^ (UInt32(0xEDB88320) if (x & 1) != 0 else UInt32(0))
        table[i] = x
    return table^
