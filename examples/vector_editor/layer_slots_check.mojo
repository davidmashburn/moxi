"""Compare per-layer paint order against a flat list and measure both."""
from std.sys import argv, size_of
from std.time import perf_counter_ns
from moxi_vector.layer_slots import LayerSlots
from moxi_vector.visibility import paint_position


comptime BLOCK = LayerSlots.BLOCK


def check() raises:
    var order = LayerSlots()
    assert not len(order) and not order.retained_bytes() and order.position(0) == -1
    order.reserve(2*BLOCK+7)
    var reference = List[Int]()
    var next = 9
    for end in [1,2,3,BLOCK-1,BLOCK,BLOCK+1,BLOCK*2-1,BLOCK*3+5]:
        for i in range(len(order),end):
            next += 3 if i < BLOCK or i >= 2*BLOCK else 1+i%5
            order.append(next)
            reference.append(next)
        assert len(order) == end
        for i in range(end):
            assert order[i] == reference[i] and order.position(reference[i]) == i
        for slot in range(-1,next+3):
            assert order.position(slot) == paint_position(reference,slot)
    for i in range(len(order)-1,-1,-1):
        assert order.pop() == reference.pop()
        assert len(order) == i and order.position(next) == -1
        if i:
            assert order[i-1] == reference[i-1]
        if i%29 == 0:
            for j in range(5):
                order.append(next+1+j)
                assert order.position(next+1+j) == i+j
            for j in range(4,-1,-1):
                assert order.pop() == next+1+j
    for i in range(BLOCK-1):
        order.append(2*i+1)
    order.append(3*BLOCK)
    var bytes = order.retained_bytes()
    for _ in range(100):
        assert order.pop() == 3*BLOCK
        order.append(3*BLOCK)
        assert order.position(2*BLOCK-1) == -1 and order.retained_bytes() == bytes
    print("Passed layer block boundaries, gaps, reverse lookup, undo, branching and redo")


def measure[compact: Bool](count: Int, step: Int) -> UInt64:
    var order = LayerSlots()
    var flat = List[Int]()
    var worst = 0
    var start = perf_counter_ns()
    for offset in range(0,count,256):
        var begin = perf_counter_ns()
        for i in range(offset,min(count,offset+256)):
            var slot = i*step if step else 2*i+i%2
            comptime if compact:
                order.append(slot)
            else:
                flat.append(slot)
        worst = max(worst,perf_counter_ns()-begin)
    var build = perf_counter_ns()-start
    var digest = UInt64(0)
    start = perf_counter_ns()
    for i in range(count):
        comptime if compact:
            digest += UInt64(order[i])
        else:
            digest += UInt64(flat[i])
    var scan = perf_counter_ns()-start
    var seed = UInt32(1234567)
    start = perf_counter_ns()
    for _ in range(count):
        seed ^= seed << 13
        seed ^= seed >> 17
        seed ^= seed << 5
        var at = Int(seed%UInt32(count))
        comptime if compact:
            digest += UInt64(order[at])
        else:
            digest += UInt64(flat[at])
    var shuffled = perf_counter_ns()-start
    start = perf_counter_ns()
    for i in range(min(count,65536)):
        var needle = (i*7919)%(count*max(1,step))
        comptime if compact:
            digest += UInt64(order.position(needle)+1)
        else:
            digest += UInt64(paint_position(flat,needle)+1)
    var lookup = perf_counter_ns()-start
    var bytes: Int
    comptime if compact:
        bytes = order.retained_bytes()
    else:
        bytes = flat.capacity()*size_of[Int]()
    print(count,step,compact,bytes,build,worst,scan,shuffled,lookup)
    return digest


def main() raises:
    check()
    if len(argv()) > 1 and argv()[1] == "--million":
        print("rows step compact bytes build worst256 scan shuffled lookup (ns)")
        for n in [25,524289,1000000]:
            assert measure[False](n,1) == measure[True](n,1)
        for step in [2,0]:
            assert measure[True](524288,step) == measure[False](524288,step)
