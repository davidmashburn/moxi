"""History-free copy of selection channels across journal block boundaries."""
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_mask import LayerMask
from moxi_vector.studio import Studio
from moxi_vector.pixel_table import WITH_SELECTIONS
from moxi_vector.archive import encode_archive
from recovery import Recovery
import base


def refuse(mut reader: Recovery, mut book: Studio, var data: List[UInt8]) raises:
    var before = book.pixel_bytes()
    var count = book.selections.count
    try:
        reader.apply(book,data^)
    except:
        assert book.pixel_bytes() == before and count == book.selections.count
        return
    raise Error("Accepted invalid channel block")


def main() raises:
    var source = Studio()
    source.add_pixel_layer(4,1)
    source.begin_pixels(1)
    source.planes[0].put(0,0,0xDEFEDA7F)
    assert source.commit_pixels()
    var soft = PixelChannel(4,1,False)
    soft.add_alpha(0,0,[1,20,90,255])
    source.set_mask(1,LayerMask(ChannelRef(soft^)))
    var wide = PixelChannel(1025,1,False)
    for x in range(0,1025,64):
        wide.add(x,0,1)
    source.save_selection(2,ChannelRef(wide^),source.revision)
    source.save_selection(5,ChannelRef(PixelChannel(1025,1,True)),source.revision)
    var original = source.planes[0].mask.channel
    source.save_selection(7,original,source.revision)
    var header = base.manifest(source)
    assert header[1] == WITH_SELECTIONS
    var writer = base.CopyCursor()
    var mask = writer.next_pixels(source)
    var pixels = writer.next_pixels(source)
    var first = writer.next_pixels(source)
    var second = writer.next_pixels(source)
    var last = writer.next_pixels(source)
    assert first[1] == WITH_SELECTIONS and first[3] == 16 and second[3] == 1
    assert not len(writer.next_pixels(source))
    var book = Studio()
    var reader = Recovery()
    reader.apply(book,encode_archive(Studio(),1025,1))
    book.pixel_budget = source.pixel_bytes()-1
    refuse(reader,book,header.copy())
    book.pixel_budget += 1
    reader.apply(book,header.copy())
    assert book.selections.count == 1 and book.selections.recall(5).coverage(1024,0) == 255
    refuse(reader,book,first.copy())
    reader.apply(book,mask.copy())
    reader.apply(book,pixels.copy())
    assert book.planes[0].mask.channel.coverage(1,0,0) == 20
    refuse(reader,book,last.copy())
    reader.apply(book,first.copy())
    assert reader.prefix.pending() and not book.selections.get(2).active()
    reader.apply(book,second.copy())
    assert reader.prefix.pending() and book.selections.recall(2).coverage(1024,0) == 255
    reader.apply(book,last^)
    assert not reader.prefix.pending() and not book.cursor and book.selections.count == 3
    assert book.selections.recall(7).coverage(2,0) == 90
    assert book.planes[0].sample(0,0) == 0xDEFEDA7F and book.pixel_bytes() == source.pixel_bytes()
    assert base.manifest(book) == header
    var torn = Studio()
    var cold = Recovery()
    cold.apply(torn,encode_archive(Studio(),1025,1))
    cold.apply(torn,header^)
    cold.apply(torn,mask^)
    cold.apply(torn,pixels^)
    cold.apply(torn,first^)
    second.append(0)
    refuse(cold,torn,second^)
    assert cold.prefix.pending() and not torn.selections.get(2).active()
    print("Passed mixed selection snapshots, block order, budgets and torn copies")
