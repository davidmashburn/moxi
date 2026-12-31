"""Compare ZIP names, order and bytes against independent zipfile fixtures."""
from std.sys import argv
from moxi.image_stream import ImageSource, ImageStream
from moxi.zip_reader import ZipReader, ZipMember


@fieldwise_init
struct Input(ImageSource):
    var data: List[UInt8]
    var at: Int
    var chunk: Int

    def read(mut self, dest: Span[UInt8, MutAnyOrigin]) raises -> Int:
        var n = min(self.chunk,min(len(dest),len(self.data)-self.at))
        for i in range(n):
            dest[i] = self.data[self.at+i]
        self.at += n
        return n


def number(data: List[UInt8], start: Int) -> Int:
    var n = 0
    for i in range(4):
        n |= Int(data[start+i]) << (8*i)
    return n


def check(data: List[UInt8], start: Int, size: Int, count: Int, chunk: Int) raises -> Int:
    var bytes = List[UInt8](capacity=size)
    for i in range(size):
        bytes.append(data[start+i])
    var archive = ZipReader(Input(bytes^,0,chunk))
    var at = start+size
    var seen = 0
    while archive.advance():
        if count == 255:
            archive.discard()
            continue
        assert seen < count
        var length = number(data,at)
        var n = number(data,at+4)
        assert archive.stored() == (data[at+8] != 0)
        at += 9
        assert archive.name() == String(from_utf8=data[at:at+length])
        at += length
        if chunk == 1:
            var stream = ImageStream(ZipMember(archive))
            for i in range(n):
                assert stream.byte() == data[at+i]
            assert stream.at_end() and stream.position() == n
        else:
            var content = archive.contents(n)
            assert len(content) == n
            for i in range(n):
                assert content[i] == data[at+i]
        seen += 1
        at += n
    assert not archive.advance()
    if count != 255:
        assert seen == count
    return at


def misuse(data: List[UInt8], start: Int, size: Int, budget: Bool) raises:
    var bytes = List[UInt8](capacity=size)
    for i in range(size):
        bytes.append(data[start+i])
    var archive = ZipReader(Input(bytes^,0,32))
    assert archive.advance()
    var refused = False
    try:
        if budget:
            _ = archive.contents(0)
        else:
            _ = archive.advance()
    except:
        refused = True
    assert refused
    archive.discard()
    while archive.advance():
        archive.discard()


def main() raises:
    var data: List[UInt8]
    with open(argv()[1],"r") as f:
        data = f.read_bytes()
    var at = 0
    var total = 0
    while at < len(data):
        var size = number(data,at)
        var count = Int(data[at+4])
        at += 5
        var end = at+size
        if total == 1:
            misuse(data,at,size,False)
            misuse(data,at,size,True)
        for chunk in [1,16384]:
            var accepted = False
            try:
                end = check(data,at,size,count,chunk)
                accepted = True
            except error:
                if count != 255:
                    print("Rejected valid ZIP",total,chunk)
                    raise error^
            assert accepted == (count != 255), String("Wrong ZIP admission at ",total)
        at = end
        total += 1
    assert at == len(data) and total > 250
    print("Passed independent ZIP fixtures:",total)
