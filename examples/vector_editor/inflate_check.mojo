"""Read the deterministic corpus from tests/deflate_fixtures.py."""
from std.sys import argv
from moxi.inflate import ZlibReader, ZlibSource


@fieldwise_init
struct Input(ZlibSource):
    var data: List[UInt8]
    var at: Int

    def byte(mut self) raises -> UInt8:
        if self.at >= len(self.data):
            raise Error("Truncated stream")
        self.at += 1
        return self.data[self.at-1]


def number(data: List[UInt8], start: Int) -> Int:
    var n = 0
    for i in range(4):
        n |= Int(data[start+i]) << (8*i)
    return n


def verify[raw: Bool](data: List[UInt8], start: Int, size: Int, count: Int, valid: Bool, batch: Bool) raises:
    var bytes = List[UInt8](capacity=size)
    for i in range(size):
        bytes.append(data[start+i])
    if valid:
        bytes.append(0xAB)
    var reader = ZlibReader[Input,raw](Input(bytes^,0),count)
    if batch:
        for i in range(0,count,4097):
            var row = List[UInt8](length=min(4097,count-i),fill=0)
            reader.read(row)
            if valid:
                for j in range(len(row)):
                    assert row[j] == data[start+size+i+j]
    else:
        for i in range(count):
            var value = reader.byte()
            if valid:
                assert value == data[start+size+i]
    var source = reader^.finish_and_take()
    if source.at != size:
        raise Error("Trailing bytes or read beyond member")
    if valid:
        assert source.byte() == 0xAB


def main() raises:
    var data: List[UInt8]
    with open(argv()[1],"r") as f:
        data = f.read_bytes()
    var at = 0
    var total = 0
    while at < len(data):
        var size = number(data,at)
        var count = number(data,at+4)
        var valid = data[at+8] != 0
        var raw = data[at+9] != 0
        at += 10
        for batch in [False,True]:
            var accepted = False
            try:
                if raw:
                    verify[True](data,at,size,count,valid,batch)
                else:
                    verify[False](data,at,size,count,valid,batch)
                accepted = True
            except error:
                if valid:
                    print("Failed valid fixture",total,size,count)
                    raise error^
            assert accepted == valid, String("Wrong decompression admission at ",total)
        at += size+(count if valid else 0)
        total += 1
    assert at == len(data) and total > 150
    print("Passed independent zlib and raw DEFLATE fixtures:",total)
