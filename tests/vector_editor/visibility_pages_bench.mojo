"""Visible positions in paint order and in reverse, using the document budget.

Run with mojo run -j 2 -O3 -D ASSERT=all -I src tests/vector_editor/visibility_pages_bench.mojo
"""
from std.time import perf_counter_ns
from moxi_vector.visibility import InkBounds, PaintVisibility, VisibilityCursor
from moxi_vector.studio import VISIBILITY_BUDGET


comptime ROWS = 1_000_000
comptime TRIALS = 12
comptime REPEATS = 16


def query(index: PaintVisibility, view: InkBounds, reverse: Bool) raises -> Int:
    var digest = 0
    var hits = 0
    var position = ROWS
    if reverse:
        while True:
            var previous = index.previous_candidate(position,view)
            if previous < 0:
                break
            if previous >= position or not index.cached_bounds(previous).overlaps(view):
                raise Error("Invalid reverse candidate")
            position = previous
            hits += 1
            digest += position+1
    else:
        var cursor = VisibilityCursor(index,view,ROWS)
        position = -1
        while True:
            var following = cursor.next(index)
            if following < 0:
                break
            if following <= position or not index.cached_bounds(following).overlaps(view):
                raise Error("Invalid forward candidate")
            position = following
            hits += 1
            digest += position+1
    if hits != 16:
        raise Error("Incomplete visible range")
    return digest


def measure(interleaved: Bool) raises:
    var index = PaintVisibility(VISIBILITY_BUDGET)
    var start = perf_counter_ns()
    # In paint order the boxes are either neighbors or spread across
    # the scene. The odd stride is coprime with the number of rows.
    for i in range(ROWS):
        var x = Float64((i*7919)%ROWS if interleaved else i)
        if not index.append(InkBounds(x,0,x+0.5,1)):
            raise Error("Visibility cache exhausted")
    print("spread",Int(interleaved),"build_ns",perf_counter_ns()-start,"bytes",index.retained_bytes())
    if index.count() != ROWS or index.retained_bytes() > VISIBILITY_BUDGET:
        raise Error("Invalid visibility cache")
    for trial in range(TRIALS+2):
        var left = (trial*142857+4079)%(ROWS-16)
        var view = InkBounds(Float64(left),-1,Float64(left+15),2)
        var expected = 0
        for x in range(left,left+16):
            # Recover the input ordinal independently of the index.
            var pos = (x*17679)%ROWS if interleaved else x
            expected += pos+1
        for direction in range(2):
            var reverse = (trial+direction)%2 == 1
            var before = perf_counter_ns()
            var digest = 0
            for _ in range(REPEATS):
                digest += query(index,view,reverse)
            var elapsed = (perf_counter_ns()-before)//REPEATS
            if digest != expected*REPEATS:
                raise Error("Unexpected visible ordinals")
            if trial >= 2:
                print("spread",Int(interleaved),"trial",trial-2,"reverse",Int(reverse),"ns",elapsed,"digest",digest)


def main() raises:
    measure(False)
    measure(True)
