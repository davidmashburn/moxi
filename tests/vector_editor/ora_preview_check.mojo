"""Verify merged page clipping, replay, and proportional thumbnail output."""
from std.sys import argv
from moxi.compositing import BlendMode
from moxi.pixel_thumbnail import Thumbnail, ThumbnailRows
from moxi.pixel_tiles import TileBounds
from moxi.png_writer import PngRows, PngWriter
from moxi_vector.ora_preview import MergedRows
from moxi_vector.studio import Studio, PixelOrigin, LayerStyle


def render[R: PngRows](mut rows: R, source: R.Source, w: Int, h: Int) raises -> List[UInt8]:
    var png = PngWriter(TileBounds(0,0,w,h))
    var data = List[UInt8]()
    var done = False
    while not done:
        done = png.advance_rows(rows,source)
        assert 0 < len(png.output) <= 8192+128
        for byte in png.output:
            data.append(byte)
    return data^


def small() raises:
    var mini = Thumbnail(2,1)
    assert mini.width == 2 and mini.height == 1
    var pixels: List[UInt32] = [0x123456FF,0x234567FF]
    var reader = ThumbnailRows()
    var rejected = False
    try:
        reader.gather(mini,0,0,2,pixels)
    except:
        rejected = True
    assert rejected
    mini.append(0,0,1,pixels)
    rejected = False
    try:
        mini.append(0,0,1,pixels)
    except:
        rejected = True
    assert rejected
    pixels[0] = 0xABCDEF7F
    mini.append(1,0,1,pixels)
    reader.gather(mini,0,0,2,pixels)
    assert pixels[0] == 0x123456FF and pixels[1] == 0xABCDEF7F
    var narrow = Thumbnail(1,32768)
    assert narrow.width == 1 and narrow.height == 256


def main() raises:
    small()
    var book = Studio()
    book.add_pixel_layer(400,250)
    book.begin_pixels(1)
    for y in range(250):
        for x in range(400):
            book.planes[0].put(x,y,UInt32(0xFF0000FF if (x+y)%3 else 0x00FF0000))
    assert book.commit_pixels()
    book.layers[1].origin = PixelOrigin(111,22)
    book.add_pixel_layer(300,280)
    book.begin_pixels(2)
    for y in range(280):
        for x in range(300):
            book.planes[1].put(x,y,0x0000FFFF)
    assert book.commit_pixels()
    book.layers[2].origin = PixelOrigin(-5,-2)
    book.add_pixel_layer(1,1)
    book.begin_pixels(3)
    book.planes[2].put(0,0,0xFFFFFFFF)
    assert book.commit_pixels()
    book.layers[3].style.visible = False
    assert book.move_layer(1,3)
    book.layers[1].style = LayerStyle(True,True,50,BlendMode.NORMAL)
    var rows = MergedRows(book,513,257)
    var merged = render(rows,book,513,257)
    rows.capture = False
    assert merged == render(rows,book,513,257)
    ref mini = rows.thumbnail
    assert mini.width == 256 and mini.height == 128
    var reader = ThumbnailRows()
    var thumbnail = render(reader,mini,mini.width,mini.height)
    with open(argv()[1],"w") as out_file:
        out_file.write_bytes(merged[:])
    with open(argv()[2],"w") as out_file:
        out_file.write_bytes(thumbnail[:])
    print("Passed thumbnail order, dimensions and merged replay")
