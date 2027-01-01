"""Visible geometry under a hard per-call scan budget, including the uncached tail."""
from moxi_vector.drawing_extent import DrawingExtent
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, LayerStyle, Mark, PixelOrigin
from moxi_vector.visibility import InkBounds


def main() raises:
    var book = Studio()
    var page = InkBounds(0,0,1024,652)
    var scan = DrawingExtent()
    assert scan.advance(book,page) and scan.drawing.is_empty()
    book.append_mark(Mark([InkVertex(80,125,12)],0x102030FF))
    book.append_mark(Mark([InkVertex(5000,200,80)],0x102030FF))
    assert scan.advance(book,page) and scan.layer == book.bounds(0)
    assert book.change_layer(1,LayerStyle(True,False,100))
    book.append_mark(Mark([InkVertex(500,100,80)],0x102030FF,1))
    assert not scan.advance(book,page,2) and scan.layer_ready
    assert scan.layer == book.bounds(2) and scan.drawing.is_empty()
    assert scan.advance(book,page)
    assert scan.drawing == book.bounds(0).union(book.bounds(2))
    book.marks[2].hidden = True
    book.finish_erase([2])
    assert scan.advance(book,page) and scan.layer.is_empty() and scan.drawing == book.bounds(0)
    book.undo()
    assert scan.advance(book,page) and scan.layer == book.bounds(2)
    assert book.change_layer(1,LayerStyle(False,False,100))
    assert scan.advance(book,page) and scan.layer.is_empty() and scan.drawing == book.bounds(0)
    book.add_pixel_layer(320,240)
    assert scan.advance(book,page) and scan.layer.is_empty()
    book.begin_pixels(2)
    book.planes[0].put(90,3,0xFF00FFFF)
    assert book.commit_pixels()
    book.move_pixels(2,PixelOrigin(-50,500))
    assert scan.advance(book,page) and scan.layer == InkBounds(0,500,270,652)
    assert scan.drawing == scan.layer.union(book.bounds(0))
    book.current_layer = 0
    assert scan.advance(book,page) and scan.layer == book.bounds(0)
    var many = Studio()
    for i in range(100000):
        many.append_mark(Mark([InkVertex(Float64(i%700+70),Float64(i%500+80),4)],0xFF008080))
    var passes = 1
    while not scan.advance(many,page,4096):
        assert not scan.layer_ready and scan.drawing.is_empty()
        passes += 1
    assert passes == 25
    var measured = scan.drawing
    # The stroke guard band depends on both coordinates of each vertex.
    assert measured.contains(InkBounds(68,78,771,581))
    assert InkBounds(67.999,77.999,771.001,581.001).contains(measured)
    many.release_visibility()
    scan = DrawingExtent()
    while not scan.advance(many,page,4096):
        pass
    assert scan.drawing == measured
    var stroke = Studio()
    var points = List[InkVertex]()
    for i in range(20000):
        points.append(InkVertex(Float64(i)/100,Float64(i)/200,4))
    stroke.append_mark(Mark(points^,0xFF008080))
    stroke.release_visibility()
    scan = DrawingExtent()
    assert not scan.advance(stroke,page,100) and scan.drawing.is_empty()
    assert stroke.move_marks([0],25,30)
    assert not scan.advance(stroke,page,1) and scan.drawing.is_empty()
    passes = 1
    while not scan.advance(stroke,page,100):
        passes += 1
    assert passes == 201 and scan.drawing == stroke.bounds(0)
    stroke.append_mark(Mark([InkVertex(-100,50,4),InkVertex(900,250,4),InkVertex(700,900,4)],0xFF008080,0,True))
    while not scan.advance(stroke,page,17):
        pass
    assert scan.drawing == InkBounds(0,stroke.bounds(0).y0,900,652)
    print("Passed 100000 objects, uncached stroke, mid-scan move, erase/undo, page, hidden and pixel layers")
