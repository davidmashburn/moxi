"""One-step stacking including selection tracking and undo, without host I/O.

Run with mojo run -O3 -D ASSERT=all -I src tests/vector_editor/stack_steps_bench.mojo
Pass --million to measure only the distant pair on a million-mark layer.
"""
from std.sys import argv
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex
from moxi_vector.stacking import Depth, STACK_LIMIT
from moxi_vector.studio import Mark, Studio


def measure(mut book: Studio, stride: Int, repeats: Int) raises:
    var slots = List[Int]()
    for i in range(0,len(book.marks)-1,stride):
        slots.append(i)
    var original = slots.copy()
    var digest = 0
    for trial in range(13):
        var start = perf_counter_ns()
        for _ in range(repeats):
            for i in range(len(slots)):
                slots[i] = original[i]
            if not book.restack(slots,Depth.RAISE):
                raise Error("Expected a move")
            digest += slots[0]+slots[len(slots)-1]+book.stack_cost
            book.undo()
        var elapsed = perf_counter_ns()-start
        if trial:
            print("marks",len(book.marks),"selected",len(slots),"step_undo_ns",elapsed//repeats)
        for i in range(len(slots)):
            var pos = original[i]
            if (slots[i] != pos+1 or Int(book.marks[pos].color) != pos
                    or Int(book.marks[pos+1].color) != pos+1):
                raise Error("Selection or undo mismatch")
    book.redo()
    for i in range(len(slots)):
        if Int(book.marks[slots[i]].color) != original[i]:
            raise Error("Redo mismatch")
    book.undo()
    print("digest",digest)


def main() raises:
    var book = Studio()
    var args = argv()
    var million = len(args) == 2 and args[1] == "--million"
    var n = 1_000_000 if million else STACK_LIMIT
    for i in range(n):
        var points = List[InkVertex](capacity=1)
        points.append(InkVertex(Float64(i),100,1))
        book.append_mark(Mark(points^,UInt32(i)))
    measure(book,n-2,1024 if million else 32)
    if not million:
        measure(book,2,4)
