"""Measure retained index storage and worst 256-row append batch, with exact queries."""
from std.time import perf_counter_ns
from std.testing import assert_equal, assert_true
from moxi_vector.visibility import InkBounds, PaintVisibility, VisibilityCursor
from moxi_vector.studio import VISIBILITY_BUDGET


def scene(i: Int, scattered: Bool) -> InkBounds:
    var cell = i*48271%1_000_000 if scattered else i
    var x = Float64(cell%1000)+0.01
    var y = Float64(cell//1000)-0.03
    return InkBounds(x,y,x+0.75,y+0.875)


def measure(scattered: Bool) raises:
    var index = PaintVisibility(VISIBILITY_BUDGET)
    var start = perf_counter_ns()
    var worst = 0
    var at = 0
    for base in range(0,1_000_000,256):
        var before = perf_counter_ns()
        for i in range(base,min(base+256,1_000_000)):
            assert_true(index.append(scene(i,scattered)))
        var elapsed = perf_counter_ns()-before
        if elapsed > worst:
            worst = elapsed
            at = base
        if base == 524288 or base == 786432:
            print("capacity",index.count(),index.retained_bytes())
    var built = perf_counter_ns()-start
    assert_true(index.retained_bytes()<=VISIBILITY_BUDGET)
    print("million",scattered,index.retained_bytes(),"build_ns",built,"worst_ns",worst,"at",at)
    for step in range(3):
        var side = 1 if step == 0 else 250 if step == 1 else 1000
        var total = 0
        var digest = UInt64(0)
        var view = InkBounds(0,0,Float64(side),Float64(side))
        var before = perf_counter_ns()
        for _ in range(12):
            var cursor = VisibilityCursor(index,view,index.count())
            while True:
                var row = cursor.next(index)
                if row < 0:
                    break
                digest = digest*31+UInt64(row)
                total += 1
        var elapsed = perf_counter_ns()-before
        var expected = UInt64(0)
        var hits = 0
        for _ in range(12):
            for i in range(1_000_000):
                if scene(i,scattered).overlaps(view):
                    expected = expected*31+UInt64(i)
                    hits += 1
        assert_equal(total,hits)
        assert_equal(digest,expected)
        print("query",side,total,digest,elapsed//12)


def main() raises:
    measure(False)
    measure(True)
