"""Rolling cache boundary for mixed ink and paths on large documents."""
from recent import RecentInk, RECENT_MIN_BASE, RECENT_MARKS, RECENT_PER_MARK
from moxi_vector.boolean import BooleanOp
from moxi_vector.svg_import import import_svg_path
from moxi_vector.studio import Studio, Mark
from moxi_vector.ink import InkVertex
from moxi_vector.bezier import BezierPath


def dot(mut book: Studio):
    var p: List[InkVertex] = [InkVertex(0,0,8)]
    book.append_mark(Mark(p^,0x112233FF,0))


def curve(mut book: Studio, count: Int, fill: Bool = False) raises:
    var path = BezierPath()
    for i in range(count):
        path.append_line(Float64(i),Float64(i%2))
    if fill:
        path.set_closed(True)
    book.append_curve(path^,0x12345677,1,0,filled=fill)


def blob_history() raises:
    var book = Studio()
    var recent = RecentInk(0,-1,0,0)
    book.append_curve(import_svg_path("M0 0H30V30H0Z"),book.color,1,0,filled=True)
    book.append_curve(import_svg_path("M10 10H40V40H10Z"),book.color,1,0,filled=True)
    _ = recent.prepare(book,7,False)
    assert not recent.retains_blob(book,7,1,False)
    book.replace_fill(0,import_svg_path("M0 0H31V30H0Z"))
    assert not recent.retains_blob(book,7,1,False)
    book.replace_fill(1,import_svg_path("M10 10H45V40H10Z"))
    book.replace_fill(1,import_svg_path("M10 10H50V40H10Z"))
    assert not recent.retains_blob(book,7,0,False)
    assert not recent.retains_blob(book,8,1,False)
    assert not recent.retains_blob(book,7,1,True)
    book.layers[0].style.locked = True
    assert not recent.retains_blob(book,7,1,False)
    book.layers[0].style.locked = False
    book.color ^= 0x100
    assert not recent.retains_blob(book,7,1,False)
    book.color ^= 0x100
    # The cached image can outlive several exchanges before the next frame.
    for _ in range(2):
        assert recent.retains_blob(book,7,1,False)
        book.undo()
    assert not recent.retains_blob(book,7,1,False)
    assert recent.retains_blob(book,7,1,True)
    book.redo()
    assert recent.retains_blob(book,7,1,True)
    # Branch with a union. Its second operand lives in the cached image.
    assert book.boolean_paths(1,0,BooleanOp.UNION) == 1
    assert not book.can_redo() and not recent.retains_blob(book,7,1,False)
    book.undo()
    assert not recent.retains_blob(book,7,1,True)


def main() raises:
    blob_history()
    var book = Studio()
    var recent = RecentInk(0,-1,0,0)
    for _ in range(RECENT_MIN_BASE):
        dot(book)
    assert recent.prepare(book,1,False) == 0
    assert not recent.retains(book,1,False)
    curve(book,2)
    curve(book,3,True)
    dot(book)
    assert recent.retains(book,1,False)
    assert recent.prepare(book,1,False) == 3
    for i in range(3):
        assert recent.retains(book,1,False)
        book.undo()
        assert recent.prepare(book,1,False) == 2-i
    assert not recent.retains(book,1,False)
    for i in range(3):
        assert recent.retains(book,1,True)
        book.redo()
        assert recent.prepare(book,1,False) == i+1
    book.undo()
    book.undo()
    curve(book,4)
    assert recent.prepare(book,1,False) == 2 and not book.can_redo()
    assert not recent.retains(book,2,False)
    assert recent.prepare(book,2,True) == 0
    assert not recent.retains(book,2,False)
    for _ in range(RECENT_MARKS+2):
        curve(book,RECENT_PER_MARK)
    assert recent.prepare(book,2,False) == 4
    curve(book,RECENT_PER_MARK+1)
    assert not recent.retains(book,2,False)
    assert recent.prepare(book,2,False) == 0
    for _ in range(RECENT_MARKS+1):
        curve(book,3)
    assert recent.prepare(book,2,False) == RECENT_MARKS
    for _ in range(RECENT_MARKS):
        assert recent.retains(book,2,False)
        book.undo()
    assert not recent.retains(book,2,False)
    assert recent.prepare(book,2,False) == 0
    # A group straddling a cap must go wholly into the bitmap. A branch
    # taken after group undo can have a different object count.
    for i in range(3):
        var stage = Studio()
        dot(stage)
        curve(stage,3)
        curve(stage,4,True)
        book.append_group(stage^,0)
        assert recent.prepare(book,2,False) == min(6,3*(i+1))
    for _ in range(2):
        assert recent.retains(book,2,False)
        book.undo()
    assert not recent.retains(book,2,False)
    assert recent.retains(book,2,True)
    book.redo()
    assert recent.prepare(book,2,False) == 3
    book.undo()
    dot(book)
    assert recent.prepare(book,2,False) == 1 and not book.can_redo()
    var heavy = Studio()
    dot(heavy)
    curve(heavy,RECENT_PER_MARK+1)
    dot(heavy)
    book.append_group(heavy^,0)
    assert not recent.retains(book,2,False)
    book.undo()
    assert not recent.retains(book,2,True)
    book.redo()
    assert recent.prepare(book,2,False) == 0
    print("Recent ink mixed append, undo, redo, branch, rollover and caps passed")
