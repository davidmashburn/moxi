"""Compare complete Yjs v1 updates with a receiver-vector round trip."""

from std.collections import List
from std.time import perf_counter_ns
from ymo.binary import bytes_equal
from replica import Replica, DEFAULT_RGB, LEFT_WING, RIGHT_WING

comptime SAMPLES = 5
comptime SEED = 12773


def _same(a: Replica, b: Replica) raises:
    for wing in range(LEFT_WING, RIGHT_WING + 1):
        if a.version(wing) != b.version(wing) or a.color(wing) != b.color(wing):
            raise Error(String("Diverged on wing ", wing))
    if not bytes_equal(a.state_vector(), b.state_vector()):
        raise Error("Different client clocks")


def _deletion() raises:
    var writer = Replica(1)
    var full = Replica(2)
    var delta = Replica(3)
    writer.paint(LEFT_WING, 0)
    full.receive(writer.update())
    delta.receive(writer.diff(delta.state_vector()))
    var vector = delta.state_vector()
    if not writer.undo() or writer.color(LEFT_WING) != DEFAULT_RGB:
        raise Error("Expected a deletion-only undo")
    if not bytes_equal(writer.state_vector(), vector):
        raise Error("Deletion changed the insertion clock")
    var complete = writer.update()
    var change = writer.diff(vector)
    full.receive(complete)
    delta.receive(change)
    _same(writer, full)
    _same(writer, delta)
    print("delete-only bytes: full, vector, diff", len(complete), len(vector), len(change))


def _reconnect() raises:
    # Two parallel worlds use identical writer IDs and gestures.
    var a = Replica(1)
    var b = Replica(2)
    var x = Replica(1)
    var y = Replica(2)
    a.paint(LEFT_WING, 1)
    x.paint(LEFT_WING, 1)
    b.receive(a.update())
    y.receive(x.diff(y.state_vector()))
    a.paint(RIGHT_WING, 2)
    x.paint(RIGHT_WING, 2)
    var delayed_full = a.update()
    var delayed_diff = x.diff(y.state_vector())
    # Drop the first send. During the partition, both sides paint the
    # same wing while the unacknowledged other wing still needs repair.
    a.paint(LEFT_WING, 3)
    x.paint(LEFT_WING, 3)
    b.paint(LEFT_WING, 4)
    y.paint(LEFT_WING, 4)
    var to_a = b.update()
    var to_b = a.update()
    a.receive(to_a)
    b.receive(to_b)
    x.sync(y)
    _same(a, b)
    _same(x, y)
    _same(a, x)
    if x.color(LEFT_WING) != 4 or y.color(RIGHT_WING) != 2:
        raise Error("Reconnect lost an independent edit or changed the winner")
    for _ in range(2):
        b.receive(delayed_full)
        y.receive(delayed_diff)
    _same(a, b)
    _same(a, y)
    b.paint(RIGHT_WING, 5)
    y.paint(RIGHT_WING, 5)
    a.receive(b.update())
    x.receive(y.diff(x.state_vector()))
    _same(a, b)
    _same(x, y)
    _same(a, x)


struct _Samples:
    var encoded: List[Int]
    var applied: List[Int]
    var vectors: List[Int]
    var payload_size: Int
    var vector_size: Int

    def __init__(out self):
        self.encoded = List[Int]()
        self.applied = List[Int]()
        self.vectors = List[Int]()
        self.payload_size = 0
        self.vector_size = 0

    @no_inline
    def measure(
        mut self, writer: Replica, baseline: List[UInt8], differential: Bool
    ) raises:
        var receiver = Replica(2)
        receiver.receive(baseline)
        var vector = List[UInt8]()
        if differential:
            var start = Int(perf_counter_ns())
            vector = receiver.state_vector()
            self.vectors.append(Int(perf_counter_ns()) - start)
        var start = Int(perf_counter_ns())
        var data = writer.diff(vector) if differential else writer.update()
        var encoded = Int(perf_counter_ns()) - start
        start = Int(perf_counter_ns())
        receiver.receive(data)
        var applied = Int(perf_counter_ns()) - start
        _same(writer, receiver)
        if len(self.encoded) and (
            self.payload_size != len(data) or self.vector_size != len(vector)
        ):
            raise Error("Inconsistent sizes for the same history")
        self.payload_size = len(data)
        self.vector_size = len(vector)
        self.encoded.append(encoded)
        self.applied.append(applied)


def _median(mut ns: List[Int]) -> Int:
    for i in range(1, len(ns)):
        var j = i
        while j > 0 and ns[j] < ns[j - 1]:
            var temp = ns[j]
            ns[j] = ns[j - 1]
            ns[j - 1] = temp
            j -= 1
    return ns[len(ns) // 2]


def _measure(writer: Replica, baseline: List[UInt8], edits: Int) raises:
    var full = _Samples()
    var delta = _Samples()
    for i in range(SAMPLES):
        if i % 2 == 0:
            full.measure(writer, baseline, False)
        delta.measure(writer, baseline, True)
        if i % 2 != 0:
            full.measure(writer, baseline, False)
    print(
        edits, full.payload_size, delta.vector_size, delta.payload_size,
        _median(full.encoded), _median(delta.vectors), _median(delta.encoded),
        _median(full.applied), _median(delta.applied),
    )


def main() raises:
    _deletion()
    _reconnect()
    print("edits full_B vector_B diff_B full_enc_ns vector_ns diff_enc_ns full_apply_ns diff_apply_ns")
    var writer = Replica(1)
    var state = SEED
    for edits in range(1, 501):
        var checkpoint = edits == 1 or edits == 10 or edits == 100 or edits == 500
        var baseline = List[UInt8]()
        if checkpoint:
            baseline = writer.update()
        state = (state * 48271) % 2147483647
        writer.paint(state % 2, (state >> 1) & 0xFFFFFF)
        if checkpoint:
            _measure(writer, baseline, edits)
    print("Sync checks passed")
