"""Exercise the three-path preview without a host or any document writes."""
from moxi_vector.bezier import BezierPath
from moxi_vector.blend import START
from moxi_vector.studio import Studio
import blend_panel as bp


def add(mut book: Studio, x: Float64, loop: Bool, fill: Bool = False) raises:
    var p = BezierPath()
    p.append_line(x,0)
    p.append_line(x+40,0)
    if loop:
        p.append_line(x+40,40)
        p.append_line(x,40)
        p.set_closed(True)
    book.append_curve(p^,0x123456FF,1,0,filled=fill)


def main() raises:
    var book = Studio()
    add(book,100,True)
    add(book,200,False)
    add(book,300,True)
    var view = bp.BlendPanel.guided(book,[0,1,2])
    assert view.a == 0 and view.b == 2 and len(view.choices) == 1
    assert view.title() == "Blend · 5 copies · Open"
    assert view.batch.curves[0].knot(0).x == 180
    view.adjust(bp.BACKWARDS,0,book)
    assert view.batch.curves[0].knot(0).x == 220
    view.adjust(bp.FOLLOW,0,book)
    assert view.batch.curves[0].knot(0).x == 260
    view.adjust(bp.LESS,0,book)
    assert len(view.batch.marks) == 4
    view.adjust(bp.SPACING,0,book)
    view.adjust(bp.CLUSTER+START,0,book)
    assert view.batch.curves[1].knot(0).x > 255
    view.adjust(bp.SPACING,0,book)
    add(book,400,True)
    view = bp.BlendPanel.guided(book,[0,2,3])
    assert len(view.choices) == 3 and view.a == 2 and view.b == 3
    assert view.title() == "Blend · 5 copies · Loop"
    view.adjust(bp.AFTER,0,book)
    view.adjust(bp.FLIP,0,book)
    view.adjust(bp.BACKWARDS,0,book)
    view.adjust(bp.SPINE,0,book)
    assert view.a == 0 and view.b == 3 and view.phase == 0 and not view.reverse
    assert view.spine.backwards and len(view.batch.marks) == 5
    view.adjust(bp.SPINE,0,book)
    assert view.a == 0 and view.b == 2
    view.adjust(bp.SPINE,0,book)
    assert view.a == 2 and view.b == 3
    add(book,500,True,True)
    var failed = False
    try:
        _ = bp.BlendPanel.guided(book,[0,1,4])
    except:
        failed = True
    assert failed
    assert book.visible_count() == 5
    var pair = bp.BlendPanel(book,0,2)
    assert not len(pair.choices) and not pair.spine.active()
    assert len(pair.batch.marks) == 3
    var strokes = Studio()
    var dot = BezierPath()
    dot.append_line(0,0)
    dot.append_line(0,0)
    strokes.append_curve(dot^,0x123456FF,1,0)
    add(strokes,200,False)
    add(strokes,300,False)
    view = bp.BlendPanel.guided(strokes,[0,1,2])
    assert len(view.choices) == 2 and view.b == 2 and len(view.batch.marks) == 5
    view.adjust(bp.FOLLOW,0,strokes)
    view.adjust(bp.BACKWARDS,0,strokes)
    view.adjust(bp.SPINE,0,strokes)
    assert view.b == 1 and view.spine.follow and view.spine.backwards
    assert len(view.batch.marks) == 5
    print("Passed spine choices, fit, pairing reset, orientation, preview and ordinary blends")
