"""Rolling cache boundary for mixed ink and paths on large documents."""
from recent import RecentInk, RECENT_MIN_BASE, RECENT_MARKS, RECENT_PER_MARK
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


def main() raises:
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
