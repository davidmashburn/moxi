"""Exercise stored ZIP output, replay boundaries and failure states."""
from std.sys import argv
from moxi.image_stream import MAX_IMAGE_BYTES, ImageSource
from moxi.zip_reader import ZipReader
from moxi.zip_writer import ZipWriter, ZIP_CHUNK


@fieldwise_init
struct Bytes(ImageSource):
    var data: List[UInt8]
    var at: Int

    def read(mut self, dest: Span[UInt8, MutAnyOrigin]) raises -> Int:
        var n = min(17,min(len(dest),len(self.data)-self.at))
        for i in range(n):
            dest[i] = self.data[self.at+i]
        self.at += n
        return n


def collect(mut data: List[UInt8], writer: ZipWriter):
    for b in writer.output:
        data.append(b)


def boundary(extra: Int) raises:
    var writer = ZipWriter()
    var block = List[UInt8](length=ZIP_CHUNK,fill=17)
    # One single-byte name costs 30+1 local, 46+1 central and 22 trailer.
    var size = MAX_IMAGE_BYTES-100+extra
    for i in range(0,size,ZIP_CHUNK):
        writer.measure(block[:min(size-i,ZIP_CHUNK)])
    var rejected = False
    try:
        writer.begin("a")
    except:
        rejected = True
    assert rejected == (extra > 0)
    if rejected:
        return
    var n = len(writer.output)
    for i in range(0,size,ZIP_CHUNK):
        writer.write(block[:min(size-i,ZIP_CHUNK)])
        n += len(writer.output)
    writer.end()
    writer.finish()
    assert n+len(writer.output) == MAX_IMAGE_BYTES


def main() raises:
    var writer = ZipWriter()
    var data = List[UInt8]()
    for i in range(128):
        var name = String("data/風",i,".png")
        var block = List[UInt8](length=i*19,fill=UInt8(i))
        writer.measure(block[:i])
        writer.measure(block[i:])
        writer.begin(name)
        collect(data,writer)
        for j in range(0,len(block),37):
            writer.write(block[j:min(j+37,len(block))])
            collect(data,writer)
        writer.end()
    writer.finish()
    collect(data,writer)
    var args = argv()
    with open(args[1],"w") as f:
        f.write_bytes(data[:])
    var reader = ZipReader(Bytes(data^,0))
    for i in range(128):
        assert reader.advance() and reader.stored()
        assert reader.name() == String("data/風",i,".png")
        var member = reader.contents(4096)
        assert len(member) == i*19
        for b in member:
            assert b == UInt8(i)
    assert not reader.advance()

    for name in ["","../x","a/./b","/x","C:x","a\\b","x/","x//y","x\ny",String("a")*513]:
        var bad = ZipWriter()
        var rejected = False
        try:
            bad.begin(name)
        except:
            rejected = True
        assert rejected
    var sample = String("abc")
    var other = String("abd")
    for mode in range(11):
        var bad = ZipWriter()
        var rejected = False
        try:
            if mode == 0:
                bad.finish()
            elif mode == 1:
                bad.write(sample.as_bytes())
            elif mode == 2:
                for i in range(129):
                    bad.begin(String(i))
                    bad.end()
            else:
                bad.measure(sample.as_bytes())
                bad.begin("part")
                if mode == 3:
                    bad.end()
                elif mode == 4:
                    bad.write(other.as_bytes())
                    bad.end()
                elif mode == 5:
                    bad.begin("nested")
                elif mode == 6:
                    bad.finish()
                elif mode == 7:
                    bad.measure(other.as_bytes())
                else:
                    bad.write(sample.as_bytes())
                    if mode == 8:
                        bad.write(other.as_bytes())
                    bad.end()
                    if mode == 9:
                        bad.begin("part")
                    else:
                        bad.finish()
                        bad.begin("late")
        except:
            rejected = True
        assert rejected
        rejected = False
        try:
            bad.finish()
        except:
            rejected = True
        assert rejected
    var large = List[UInt8](length=ZIP_CHUNK+1,fill=0)
    var oversized = ZipWriter()
    oversized.measure(large[:])
    oversized.begin("large")
    var overflow = False
    try:
        oversized.write(large[:])
    except:
        overflow = True
    assert overflow
    boundary(0)
    boundary(1)
    print("Passed ZIP writer, 128 members, CRC, replay, path, state and 64 MiB boundaries")
