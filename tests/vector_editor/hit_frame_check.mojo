"""Compare frame-bounded and position-bounded picking on the same stack."""
from std.sys import argv
from std.time import perf_counter_ns
from moxi_vector.hit_probe import HitProbe
from moxi_vector.ink import InkVertex
from moxi_vector.visibility import BOUNDS_PAGE
from moxi_vector.studio import Mark, Studio


def dot(mut book: Studio, x: Int, color: UInt32 = 0x112233FF):
    book.append_mark(Mark([InkVertex(Float64(x),8,2)],color,0))


def run(book: Studio, below: Int, frame: Bool, expected: Int) raises -> Int:
    var hit = HitProbe(book,8,8,below)
    var calls = 1
    while not (hit.advance_frame(book) if frame else hit.advance(book)):
        calls += 1
        assert calls <= len(book.marks)+3
    assert hit.slot == expected
    if expected >= 0:
        assert hit.color == book.marks[expected].color
    return calls


def sparse(n: Int) raises:
    var book = Studio()
    dot(book,8)
    for _ in range(n):
        dot(book,500)
    var bytes = book.visibility_bytes
    # One disjoint run must not consume the budget for candidate marks.
    assert run(book,-1,False,0) > 1
    assert run(book,-1,True,0) == 1
    assert book.visibility_bytes == bytes
    var exact = HitProbe(book,8,8)
    assert not exact.advance(book,7,1) and exact.before == n+1-7
    dot(book,8,0xFFAABBFF)
    assert run(book,n+1,True,0) == 1
    assert run(book,0,True,n+1) == 1
    if n >= 1000000:
        for below in [-1,n+1]:
            if below < 0:
                book.marks[n+1].hidden = True
            var reverse = len(argv()) > 2 and argv()[2] == "--reverse"
            for frame in [reverse,not reverse]:
                var calls = 0
                var before = perf_counter_ns()
                for _ in range(50):
                    calls += run(book,below,frame,0)
                print("below",below,"frame",frame,"calls",calls//50,"ns",(perf_counter_ns()-before)//50)
            book.marks[n+1].hidden = False
    # Reduce the cached prefix. Unindexed positions still require work.
    book.layers[0].visibility.truncate(71)
    var tail = HitProbe(book,8,8,n+1)
    assert not tail.advance_frame(book)
    book.release_visibility()
    while not tail.advance_frame(book):
        pass
    assert tail.slot == 0


def edges() raises:
    # Exercise both sides of each block boundary and wrap to the same
    # block as the selected object. A single eligible mark never finds itself.
    for start in [0,1,30,31,32,33,63,64,65]:
        var book = Studio()
        for i in range(135):
            dot(book,8 if i == start else 500)
        assert run(book,start,True,-1) == 1
        dot(book,8,0x444444FF)
        assert run(book,start,True,135) == 1
        assert run(book,135,True,start) == 1
    # A wrapped Behind search may end partway through a page. Move a
    # previously disjoint object onto the tap, then back off by undo.
    for start in [BOUNDS_PAGE-1,BOUNDS_PAGE,BOUNDS_PAGE+1]:
        var book = Studio()
        for i in range(4*BOUNDS_PAGE+1):
            dot(book,8 if i == start else 500)
        assert run(book,start,True,-1) == 1
        var partial = HitProbe(book,8,8)
        assert not partial.advance(book,BOUNDS_PAGE+10,1)
        assert partial.before == 3*BOUNDS_PAGE-9
        assert not partial.advance(book,7,1)
        assert partial.before == 3*BOUNDS_PAGE-16
        var moved = 2*BOUNDS_PAGE+7
        assert book.move_marks([moved],-492,0)
        assert run(book,start,True,moved) == 1
        assert run(book,moved,True,start) == 1
        assert run(book,-1,True,moved) == 1
        book.undo()
        assert run(book,-1,True,start) == 1
        assert run(book,start,True,-1) == 1
    # Interleaved misses have overlapping block unions. Even with an
    # index, a frame must still stop at the individual position limit.
    var dense = Studio()
    dot(dense,8)
    for i in range(16386):
        dot(dense,4 if i%2 else 12)
    assert run(dense,-1,False,0) == 3
    assert run(dense,-1,True,0) == 3


def main() raises:
    edges()
    sparse(1000000 if len(argv()) > 1 and argv()[1] == "--million" else 32768)
    print("Passed indexed hit work, exact budget, wrap, partial prefix and eviction")
