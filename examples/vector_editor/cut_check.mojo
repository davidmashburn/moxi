"""Pressure eraser geometry, sliced queries, stacking, replay and refusal."""
from std.sys import argv
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, Mark, LayerStyle, GEOMETRY_HISTORY_BYTES
from moxi_vector.trim import Gap, MAX_CUTS
from moxi_vector.pick import InkSweep, _point_segment2
from moxi_vector.cut import add_gap, contact
from moxi_vector.erase_scan import ProgressiveEraser
from recovery import Recovery
import cut_wire


def geometry() raises:
    var a = InkVertex(0,0,4)
    var b = InkVertex(100,0,4)
    var h = contact(a,b,InkSweep(50,-200,50,200,8))
    assert abs(h.lo-0.4)<1e-10 and abs(h.hi-0.6)<1e-10
    h = contact(a,b,InkSweep(50,10,50,10,8))
    assert h.lo >= h.hi
    h = contact(a,b,InkSweep(0,0,0,0,8))
    assert h.lo == 0 and abs(h.hi-0.1)<1e-10
    # Compare analytic entry and exit against independent point queries.
    var checked = 0
    for i in range(2017):
        var x = Float64((i*41)%99-45)
        var y = Float64((i*11)%109-48)
        var u = Float64((i*19)%39-20)
        var v = Float64((i*17)%39-20)
        var s = InkSweep(x,y,x+u,y+v,Float64(i%12+1))
        a = InkVertex(-30,5,Float64(i%33+1))
        b = InkVertex(Float64(i%70-35),Float64(i%53-23),Float64(i%29+2))
        h = contact(a,b,s)
        for j in range(101):
            var t = Float64(j)/100
            var d = _point_segment2(a.x+t*(b.x-a.x),a.y+t*(b.y-a.y),s.x0,s.y0,s.x1,s.y1)
            var margin = d-(s.radius+(a.width+t*(b.width-a.width))/2)**2
            if abs(margin)>1e-8:
                assert (h.lo <= t <= h.hi) == (margin < 0)
                checked += 1
    print("cut contact comparisons",checked)


def fixture() raises -> Studio:
    var book = Studio()
    assert book.change_layer(1,LayerStyle(True,False,100))
    book.current_layer = 0
    for i in range(7):
        var p = List[InkVertex]()
        var y = Float64(i*10)
        if i == 4:
            p.append(InkVertex(24,y,4))
        else:
            p.append(InkVertex(0,y,4))
            p.append(InkVertex(100,y,8))
        book.append_mark(Mark(p^,UInt32(0x10+i),i%2,i == 6))
    var slots: List[Int] = [0]
    assert book.move_marks(slots,5,5)
    return book^


def check(book: Studio):
    assert len(book.marks) == 11 and book.layers[0].erased == 1
    assert book.marks[9].hidden and book.marks[9].color == 0x14
    assert book.marks[10].filled and book.marks[10].color == 0x16
    assert book.marks[1].color == 0x11 and not book.marks[1].hidden
    for i in range(3):
        var slot = book.layers[0].slots[i]
        assert book.marks[slot].color == 0x10 and book.offset(slot).x == 5
        slot = book.layers[0].slots[i+3]
        assert book.marks[slot].color == 0x12 and book.offset(slot).x == 0
    for i in range(len(book.layers[0].slots)):
        var slot = book.layers[0].slots[i]
        var box = book.layers[0].visibility.cached_bounds(i)
        assert box.x0 == book.bounds(slot).x0 and box.x1 == book.bounds(slot).x1


def edge_cases() raises:
    var book = Studio()
    var p: List[InkVertex] = [InkVertex(0,0,2),InkVertex(0,0,10),InkVertex(10,0,10)]
    book.append_mark(Mark(p^,0x102030FF))
    var q = ProgressiveEraser(book,5,0,1,cutting=True)
    q.seal()
    assert not q.advance(book,1,1) and q.points == 1
    while not q.advance(book,1,1):
        pass
    var gaps = q.take_gaps(book)
    assert len(gaps) == 1 and gaps[0].first == 0.75 and gaps[0].last == 2
    book.cut_ink(gaps)
    assert len(book.marks[0].points) == 2 and book.marks[0].points[1].width == 8
    book.undo()
    assert len(book.marks[0].points) == 3
    var merged = List[Gap]()
    add_gap(merged,Gap(1,8,10))
    add_gap(merged,Gap(1,0,2))
    add_gap(merged,Gap(1,4,5))
    add_gap(merged,Gap(2,8,9))
    add_gap(merged,Gap(1,2,8))
    assert len(merged) == 2 and merged[0].slot == 2 and merged[1].first == 0 and merged[1].last == 10
    for _ in range(MAX_CUTS+1):
        var dot: List[InkVertex] = [InkVertex(0,0,1)]
        book.append_mark(Mark(dot^,0x112233FF))
    var full = ProgressiveEraser(book,0,0,10,cutting=True)
    full.seal()
    var before = book.revision
    var denied = False
    try:
        while not full.advance(book,128,512):
            pass
    except:
        denied = True
    assert denied and book.revision == before and book.hidden_count == 0


def dense(mut book: Studio, n: Int, affected: Int, partial: Bool = False) raises:
    # Split every second line at the back of a deep suffix. Verify every row
    # against the original arithmetic sequence including the untouched front.
    var first = n-affected+MAX_CUTS-1
    var gaps = List[Gap]()
    for i in range(MAX_CUTS):
        gaps.append(Gap(first+2*(MAX_CUTS-1-i),0.25,0.75))
    var journal = Recovery()
    journal.has_header = True
    if partial:
        book.layers[0].visibility.truncate(first+719)
    var data = cut_wire.encode(gaps)
    var start = perf_counter_ns()
    journal.apply(book,data^)
    var published = perf_counter_ns()-start
    assert len(book.marks) == n+MAX_CUTS
    for k in range(2):
        var pos = 0
        for j in range(n):
            var split = j >= first and j-first < 2*MAX_CUTS and (j-first)%2 == 0
            for i in range(2 if split else 1):
                ref p = book.marks[pos].points
                assert p[0].x == Float64(j*10) and p[1].x == p[0].x
                assert p[0].y == (75.0 if i else 0.0)
                assert p[1].y == (25.0 if split and not i else 100.0)
                ref vis = book.layers[0].visibility
                if pos < vis.count():
                    if not partial or pos < first:
                        assert vis.cached_bounds(pos) == book.bounds(pos)
                    else:
                        assert vis.previous_candidate(pos+1,book.bounds(pos)) == pos
                    assert vis.block_overlaps(pos//32,book.bounds(pos))
                pos += 1
        assert pos == n+MAX_CUTS
        start = perf_counter_ns()
        book.undo()
        var undone = perf_counter_ns()-start
        assert len(book.marks) == n and book.geometry_bytes == 0
        for j in range(n):
            if partial:
                assert book.layers[0].visibility.previous_candidate(j+1,book.bounds(j)) == j
            assert book.marks[j].points[0].x == Float64(j*10)
            assert book.marks[j].points[0].y == 0 and book.marks[j].points[1].y == 100
        if not k:
            start = perf_counter_ns()
            book.redo()
            print("dense cuts",MAX_CUTS,"span",affected,"publish_ns",published,"undo_ns",undone,
                  "redo_ns",perf_counter_ns()-start)
    if affected == 65536:
        gaps[MAX_CUTS-1].slot -= 1
        var refused = False
        try:
            book.cut_ink(gaps)
        except:
            refused = True
        assert refused and len(book.marks) == n and book.can_redo()


def scale_test(n: Int) raises:
    var book = Studio()
    for i in range(n):
        var x = Float64(i*10)
        var p: List[InkVertex] = [InkVertex(x,0,3),InkVertex(x,100,3)]
        book.append_mark(Mark(p^,0x112233FF))
    var start = perf_counter_ns()
    var q = ProgressiveEraser(book,Float64((n-1)*10),50,3,cutting=True)
    q.seal()
    var chunks = 0
    var peak = UInt64(0)
    while True:
        var t = perf_counter_ns()
        var done = q.advance(book,128,512)
        peak = max(peak,UInt64(perf_counter_ns()-t))
        chunks += 1
        if done:
            break
    var gaps = q.take_gaps(book)
    assert len(gaps) == 1 and gaps[0].slot == n-1
    var publish = perf_counter_ns()
    book.cut_ink(gaps)
    var end = perf_counter_ns()
    assert len(book.marks) == n+1
    book.undo()
    assert len(book.marks) == n
    print("cut marks",n,"chunks",chunks,"points",q.points,"search_ns",publish-start,
          "max_chunk_ns",peak,"publish_ns",end-publish,"journal",len(cut_wire.encode(gaps)))
    dense(book,n,2048)
    dense(book,n,min(n,65536))
    dense(book,n,2048,partial=True)


def main() raises:
    geometry()
    edge_cases()
    scale_test(1_000_000 if len(argv()) > 1 and argv()[1] == "--large" else 8192)
    var book = fixture()
    var q = ProgressiveEraser(book,24,-20,5,cutting=True)
    assert q.enqueue(24,80) and q.enqueue(77,80) and q.enqueue(77,-20)
    q.seal()
    while not q.advance(book,1,1):
        assert len(book.marks) == 7 and not book.marks[4].hidden
    var gaps = q.take_gaps(book)
    assert len(gaps) == 5
    var data = cut_wire.encode(gaps)
    assert len(data) == 103
    var cold = Recovery()
    cold.has_header = True
    var ptr = Int(book.marks[0].points.unsafe_ptr())
    cold.apply(book,data.copy())
    for _ in range(3):
        check(book)
        book.undo()
        assert len(book.marks) == 7 and not book.marks[4].hidden and book.hidden_count == 0
        assert Int(book.marks[0].points.unsafe_ptr()) == ptr and book.geometry_bytes == 0
        book.redo()
    book.undo()
    var revision = book.revision
    for i in range(7):
        var bad = gaps.copy()
        if i == 0:
            bad[4].last = 3
        elif i == 1:
            bad[4].first = 0
        elif i == 2:
            bad[3].slot = 1
        elif i == 3:
            bad[0].slot = 6
        elif i == 4:
            book.layers[0].style.locked = True
        elif i == 5:
            book.geometry_bytes = GEOMETRY_HISTORY_BYTES
        var record = cut_wire.encode(bad)
        if i == 6:
            _ = record.pop()
        var failed = False
        try:
            cold.apply(book,record^)
        except:
            failed = True
        book.geometry_bytes = 0
        book.layers[0].style.locked = False
        assert failed and book.revision == revision and book.can_redo()
    book.cut_ink(gaps)
    check(book)
    assert not book.can_redo()
    print("cut rollback, layered placement, hidden counts, atomic replay and redo passed")
