"""Streaming SVG equivalence, failure, bounds and resource experiments.

Build with tests/vector_svg_stream.c linked (clang -c, mojo build -Xlinker .o).
Default: all contracts + 1k-stroke timings; --many 1k/100k marks, --giant
one million pressure vertices, --buffered-big legacy 10k-mark RSS baseline.
No filesystem calls are performed by the test binary or the C sink.
"""
from std.collections import List
from std.ffi import external_call
from std.math import sin
from std.sys import argv
from std.testing import assert_true, assert_equal
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex
from moxi_vector.svg_ink import SvgInkWriter, svg_ink
from moxi_vector.svg_stream import SvgByteSink, HostedSvgSink, SvgStream, SvgStreamState, SvgMarkCursor, SvgMarkPhase

comptime FNV_OFFSET: UInt64 = 14695981039346656037
comptime FNV_PRIME: UInt64 = 1099511628211


struct MemorySink(SvgByteSink):
    var text: String
    var short_limit: Int
    var calls: Int
    var fail_after: Int
    var raise_error: Bool

    def __init__(out self, short_limit: Int = 0, fail_after: Int = -1, raise_error: Bool = False):
        self.text = String()
        self.short_limit = short_limit
        self.calls = 0
        self.fail_after = fail_after
        self.raise_error = raise_error

    def write(mut self, data: Span[UInt8, _]) raises -> Int:
        self.calls += 1
        if self.fail_after >= 0 and self.text.byte_length() >= self.fail_after:
            if self.raise_error:
                raise Error("Injected sink exception")
            return -1
        var n = len(data)
        if self.short_limit > 0:
            n = min(n,self.short_limit)
        if self.fail_after >= 0:
            n = min(n,self.fail_after-self.text.byte_length())
        self.text += String(from_utf8_lossy=data[:n])
        return n


struct CountingSink(SvgByteSink):
    var bytes: Int
    var largest: Int
    var calls: Int

    def __init__(out self):
        self.bytes = 0
        self.largest = 0
        self.calls = 0

    def write(mut self, data: Span[UInt8, _]) raises -> Int:
        self.bytes += len(data)
        self.largest = max(self.largest,len(data))
        self.calls += 1
        return len(data)


def hash_text(value: String) -> UInt64:
    var result = FNV_OFFSET
    for byte in value.as_bytes():
        result = (result^UInt64(byte))*FNV_PRIME
    return result


def points(count: Int, pressure: Bool = False, integral: Bool = False) -> List[InkVertex]:
    var result = List[InkVertex](capacity=count)
    for i in range(count):
        var width: Float64 = 6
        if pressure:
            width = 3+Float64(i%13)*0.5
        var x = 10+Float64(i)*0.7
        var y = 20+sin(Float64(i)*0.2)*8
        if integral:
            x = Float64(i)
            y = Float64(i%2)
        result.append(InkVertex(x,y,width))
    return result^


def compatibility() raises:
    for shape in range(8):
        var sample = points(37,shape%2 == 1)
        if shape == 2:
            sample = points(1)
        elif shape == 3:
            sample = points(4,True)
            sample[1].x = sample[0].x
            sample[1].y = sample[0].y
        elif shape == 4:
            sample = points(5)
            sample[2].x = -100
        elif shape == 5:
            sample = points(3,True)
            sample[0].width = 0.00001
        elif shape == 6:
            sample[0].x = -10000000000.125
        elif shape == 7:
            sample = points(1000,True)
        var color: UInt32
        if shape%3 == 0:
            color = 0xffaabbff
        elif shape%3 == 1:
            color = 0xffffffff
        else:
            color = 0x00000000
        var old = SvgInkWriter()
        old.begin_page(800,600)
        var old_stats = old.append_mark(sample,color)
        old.finish_page()
        var stream = SvgStream[MemorySink](MemorySink(7),chunk_bytes=64)
        stream.begin_page(800,600)
        var stats = stream.append_mark(sample,color)
        stream.finish_page()
        assert_equal(stream.sink.text,old.text)
        assert_equal(stats.bytes,old_stats.bytes)
        assert_equal(stats.exact_fallback,old_stats.exact_fallback)
        assert_equal(stats.centerline,old_stats.centerline)
        assert_equal(stream.accepted,old.text.byte_length())
        assert_equal(stream.delivered,stream.accepted)
        assert_true(stream.max_buffered <= 64)
        assert_true(stream.state == SvgStreamState.FINISHED)
        external_call["moxi_svg_test_reset",NoneType](Int(0),Int(5),Int(-1))
        var native = SvgStream[HostedSvgSink](HostedSvgSink(),chunk_bytes=127)
        native.begin_page(800,600)
        _ = native.append_mark(sample,color)
        native.finish_page()
        assert_equal(external_call["moxi_svg_test_hash",UInt64](),hash_text(old.text))
        assert_equal(external_call["moxi_svg_test_count",UInt64](),UInt64(old.text.byte_length()))
        assert_true(external_call["moxi_svg_test_largest",UInt64]() <= 127)
    print("PASS byte identity: pressure, dots, retrace, stationary, thin, huge coordinates, unsigned RGBA + C short writes")


def failures() raises:
    var sample = points(30,True)
    for mode in range(3):
        external_call["moxi_svg_test_reset",NoneType](Int(mode),Int(11),Int(93))
        var stream = SvgStream[HostedSvgSink](HostedSvgSink(),chunk_bytes=64)
        var failed = False
        try:
            stream.begin_page(800,600)
            _ = stream.append_mark(sample,0xffffffff)
            stream.finish_page()
        except:
            failed = True
        assert_true(failed)
        assert_true(stream.state == SvgStreamState.FAILED)
        assert_equal(stream.delivered,93)
        var calls = external_call["moxi_svg_test_calls",UInt64]()
        try:
            stream.flush()
        except:
            pass
        assert_equal(external_call["moxi_svg_test_calls",UInt64](),calls)
    var raising = SvgStream[MemorySink](MemorySink(5,101,True),chunk_bytes=64)
    var rejected = False
    try:
        raising.begin_page(1,1)
        _ = raising.append_mark(sample,0xff000080)
    except:
        rejected = True
    assert_true(rejected)
    assert_true(raising.state == SvgStreamState.FAILED)
    for limit in range(0,350):
        var bounded = SvgStream[CountingSink](CountingSink(),max_bytes=limit,chunk_bytes=64)
        rejected = False
        try:
            bounded.begin_page(800,600)
            _ = bounded.append_mark(sample,0xff00aaff)
            bounded.finish_page()
        except:
            rejected = True
        assert_true(rejected)
        assert_true(bounded.accepted <= limit)
        assert_true(bounded.delivered <= limit)
        assert_true(bounded.sink.bytes <= limit)
        assert_true(bounded.state == SvgStreamState.FAILED)
    var valid = SvgStream[MemorySink](MemorySink())
    valid.begin_page(1,1)
    valid.flush()
    var before = valid.delivered
    sample[20].x = Float64(1)/Float64(0)
    rejected = False
    try:
        _ = valid.append_mark(sample,0xff0000ff)
    except:
        rejected = True
    assert_true(rejected)
    assert_equal(valid.delivered,before)
    assert_equal(valid.accepted,before)
    var old = SvgInkWriter()
    sample = points(4,True)
    old.begin_page(800,600)
    for _ in range(10):
        _ = old.append_mark(sample,0x8000ff80)
    old.finish_page()
    var boundary = old.text.byte_length()
    var exact_cap = SvgStream[MemorySink](MemorySink(),max_bytes=boundary,chunk_bytes=64)
    exact_cap.begin_page(800,600)
    for _ in range(10):
        _ = exact_cap.append_mark(sample,0x8000ff80)
    exact_cap.finish_page()
    assert_equal(exact_cap.sink.text,old.text)
    var tight = SvgStream[CountingSink](CountingSink(),max_bytes=boundary-1,chunk_bytes=64)
    tight.begin_page(800,600)
    for _ in range(10):
        _ = tight.append_mark(sample,0x8000ff80)
    rejected = False
    try:
        tight.finish_page()
    except:
        rejected = True
    assert_true(rejected)
    assert_true(tight.delivered <= boundary-1)
    assert_true(tight.exceeded_limit and not exact_cap.exceeded_limit)
    print("PASS zero/negative/oversized writes, thrown error, poisoned state, byte caps0..349, exact/one-short page caps and validation preflight")


def offsets_exactness() raises:
    var sample = points(10,True)
    var legacy = svg_ink(sample,0x8000ff80)
    var shifted = SvgStream[MemorySink](MemorySink())
    shifted.begin_page(800,600)
    _ = shifted.append_mark(sample,0x8000ff80,12.25,-9.5)
    shifted.finish_page()
    assert_true(shifted.sink.text.find(String('<g transform="translate(12.25 -9.5)">',legacy,'</g>\n')) >= 0)
    assert_true(shifted.sink.text.find('rgb(128,0,255)') >= 0)
    assert_true(shifted.sink.text.find('opacity="0.5019607843137255"') >= 0)
    var ordinary = points(3)
    ordinary[0].x = 0.123456789012345
    var exact = SvgStream[MemorySink](MemorySink(),exact=True)
    exact.begin_page(800,600)
    var stats = exact.append_mark(ordinary,0xffffffff)
    exact.finish_page()
    assert_true(stats.exact_fallback)
    assert_true(exact.sink.text.find('0.123456789012345') >= 0)
    var bad_offset = SvgStream[CountingSink](CountingSink())
    bad_offset.begin_page(800,600)
    var before = bad_offset.accepted
    var rejected = False
    try:
        _ = bad_offset.append_mark(sample,0xffffffff,0,Float64(1)/Float64(0))
    except:
        rejected = True
    assert_true(rejected)
    assert_equal(bad_offset.accepted,before)
    assert_true(bad_offset.state == SvgStreamState.FAILED)
    var old_order = SvgInkWriter()
    var order = SvgStream[MemorySink](MemorySink(3))
    old_order.begin_page(800,600)
    order.begin_page(800,600)
    for i in range(4):
        var color = UInt32(0x80112200)+UInt32(i)
        _ = old_order.append_mark(sample,color)
        _ = order.append_mark(sample,color)
    old_order.finish_page()
    order.finish_page()
    assert_equal(old_order.text,order.sink.text)
    var integer = points(1000,False,True)
    var normal = SvgStream[CountingSink](CountingSink(),exact=True)
    var compact = SvgStream[CountingSink](CountingSink(),exact=True,compact_integrals=True)
    var t0 = perf_counter_ns()
    normal.begin_page(800,600)
    _ = normal.append_mark(integer,0xffffffff)
    normal.finish_page()
    var t1 = perf_counter_ns()
    compact.begin_page(800,600)
    _ = compact.append_mark(integer,0xffffffff)
    compact.finish_page()
    var t2 = perf_counter_ns()
    assert_true(compact.accepted < normal.accepted)
    print("EXACT integral bytes=",normal.accepted," compact=",compact.accepted,
          " normal_ms=",Float64(t1-t0)/1e6," compact_ms=",Float64(t2-t1)/1e6)
    var integral = SvgStream[MemorySink](MemorySink(),exact=True,compact_integrals=True)
    integral.begin_page(800,600)
    _ = integral.append_mark(integer,0xffffffff)
    integral.finish_page()
    var expected = String('<path fill="none" stroke="rgb(255,255,255)" stroke-width="6" stroke-linecap="round" stroke-linejoin="round" d="M0 0L')
    for i in range(1,1000):
        if i > 1:
            expected += " "
        expected += String(i," ",i%2)
    expected += '\"/>\n'
    assert_true(integral.sink.text.find(expected) >= 0)
    print("PASS exact numbers, offsets, alpha, painter order and lossless integral token oracle")


def benchmark(count: Int = 1000, pressure: Bool = True) raises:
    var sample = points(32,pressure)
    var t0 = perf_counter_ns()
    var old = SvgInkWriter(128*1024*1024)
    old.begin_page(800,600)
    for i in range(count):
        _ = old.append_mark(sample,UInt32(i)*UInt32(7919))
    old.finish_page()
    var t1 = perf_counter_ns()
    var stream = SvgStream[CountingSink](CountingSink())
    stream.begin_page(800,600)
    for i in range(count):
        _ = stream.append_mark(sample,UInt32(i)*UInt32(7919))
    stream.finish_page()
    var t2 = perf_counter_ns()
    assert_equal(stream.accepted,old.text.byte_length())
    print("BENCH marks=",count," pressure=",pressure," bytes=",stream.accepted,
          " buffered_ms=",Float64(t1-t0)/1e6," stream_ms=",Float64(t2-t1)/1e6,
          " chunk_capacity=",stream.buffer.capacity()," max_buffered=",stream.max_buffered,
          " writes=",stream.sink.calls)


def many_marks(count: Int) raises:
    var sample = points(8,True)
    var stream = SvgStream[CountingSink](CountingSink())
    stream.begin_page(800,600)
    var t0 = perf_counter_ns()
    for i in range(count):
        _ = stream.append_mark(sample,UInt32(i)*UInt32(7919),Float64(i%5),0)
    stream.finish_page()
    print("MANY marks=",count," bytes=",stream.delivered," ms=",Float64(perf_counter_ns()-t0)/1e6,
          " buffer_capacity=",stream.buffer.capacity()," max_offered=",stream.sink.largest)
    assert_true(stream.sink.largest <= 4096)
    assert_equal(stream.sink.bytes,stream.delivered)


def giant_mark() raises:
    var sample = points(1_000_000,True)
    var stream = SvgStream[CountingSink](CountingSink())
    var t0 = perf_counter_ns()
    stream.begin_page(800,600)
    var stats = stream.append_mark(sample,0xff000080)
    stream.finish_page()
    print("GIANT points=",stats.source_points," bytes=",stream.delivered," ms=",Float64(perf_counter_ns()-t0)/1e6,
          " buffer_capacity=",stream.buffer.capacity()," max_offered=",stream.sink.largest)
    assert_equal(stats.source_points,1_000_000)
    assert_true(stream.sink.largest <= 4096)
    assert_true(stream.delivered > 16*1024*1024)



def resumable_checks() raises:
    for pressure in range(2):
        var sample = points(1001,pressure != 0)
        for budget_case in range(4):
            var budget = 1
            if budget_case == 1:
                budget = 7
            elif budget_case == 2:
                budget = 256
            elif budget_case == 3:
                budget = 512
            var old = SvgInkWriter()
            old.begin_page(800,600)
            var expected = old.append_mark(sample,0xff008080)
            old.finish_page()
            var stream = SvgStream[MemorySink](MemorySink(11),chunk_bytes=127)
            stream.begin_page(800,600)
            var header_end = stream.accepted
            var cursor = SvgMarkCursor(len(sample),0xff008080)
            var done = False
            var total_work = 0
            while not done:
                var before = stream.accepted
                done = cursor.advance(stream,sample,budget)
                var work = cursor.last_classified+cursor.last_emitted
                assert_true(work <= budget and work > 0)
                total_work += work
                assert_true(stream.accepted-before <= 1024*(budget+1))
                if cursor.classified < len(sample):
                    assert_equal(stream.accepted,header_end)
                    assert_true(stream.state == SvgStreamState.MARK)
            assert_equal(total_work,2*len(sample))
            assert_equal(cursor.stats.bytes,expected.bytes)
            assert_equal(cursor.classified,len(sample))
            assert_equal(cursor.emitted,len(sample))
            var before = stream.accepted
            assert_true(cursor.advance(stream,sample,budget))
            assert_equal(before,stream.accepted)
            stream.finish_page()
            assert_equal(stream.sink.text,old.text)
    var sample = points(30,True)
    var stream = SvgStream[CountingSink](CountingSink())
    stream.begin_page(800,600)
    var cursor = SvgMarkCursor(len(sample),0xffffffff)
    assert_true(not cursor.advance(stream,sample,7))
    var interleave_rejected = False
    try:
        _ = stream.append_mark(sample,0xffffffff)
    except:
        interleave_rejected = True
    assert_true(interleave_rejected)
    var copied = sample.copy()
    var rejected = False
    try:
        _ = cursor.advance(stream,copied,7)
    except:
        rejected = True
    assert_true(rejected)
    assert_true(stream.state == SvgStreamState.FAILED)
    assert_true(cursor.phase == SvgMarkPhase.FAILED)
    var invalid = SvgStream[CountingSink](CountingSink())
    invalid.begin_page(800,600)
    var pending = SvgMarkCursor(len(sample),0xffffffff)
    rejected = False
    try:
        _ = pending.advance(invalid,sample,0)
    except:
        rejected = True
    assert_true(rejected)
    assert_true(invalid.state == SvgStreamState.FAILED)
    # An invalid final point must fail in preflight, before any mark bytes.
    var late = SvgStream[CountingSink](CountingSink())
    late.begin_page(800,600)
    var before = late.accepted
    sample[29].width = -1
    var preflight = SvgMarkCursor(len(sample),0xffffffff)
    rejected = False
    try:
        while not preflight.advance(late,sample,7):
            assert_equal(late.accepted,before)
    except:
        rejected = True
    assert_true(rejected)
    assert_equal(late.accepted,before)
    print("PASS resumable budgets1/7/256/512, both phases, exact bytes, preflight, identities and interleave guards")


def percentiles(mut values: List[Float64]) -> Float64:
    # Small timing sample list; insertion sort stays outside measured advances.
    for i in range(1,len(values)):
        var value = values[i]
        var j = i
        while j > 0:
            if values[j-1] <= value:
                break
            values[j] = values[j-1]
            j -= 1
        values[j] = value
    return values[(len(values)-1)*95//100]


def burst_benchmark(budget: Int) raises:
    var sample = points(1_000_000,True)
    external_call["moxi_svg_test_reset",NoneType](Int(0),Int(0),Int(-1))
    var stream = SvgStream[HostedSvgSink](HostedSvgSink())
    stream.begin_page(800,600)
    var cursor = SvgMarkCursor(len(sample),0xff000080)
    var classify_us = List[Float64]()
    var emit_us = List[Float64]()
    var max_us: Float64 = 0
    var done = False
    var start = perf_counter_ns()
    while not done:
        var was_classifying = cursor.classified < len(sample)
        var before = perf_counter_ns()
        done = cursor.advance(stream,sample,budget)
        var elapsed = Float64(perf_counter_ns()-before)/1000
        if was_classifying:
            classify_us.append(elapsed)
        else:
            emit_us.append(elapsed)
        max_us = max(max_us,elapsed)
        assert_true(cursor.last_classified+cursor.last_emitted <= budget)
    stream.finish_page()
    var total_ms = Float64(perf_counter_ns()-start)/1e6
    var classify_p95 = percentiles(classify_us)
    var emit_p95 = percentiles(emit_us)
    assert_equal(external_call["moxi_svg_test_count",UInt64](),UInt64(stream.accepted))
    assert_equal(stream.delivered, stream.accepted)
    print("BURST budget=",budget," vertices=",len(sample)," bytes=",stream.delivered,
          " classify_median_us=",classify_us[len(classify_us)//2]," classify_p95_us=",classify_p95,
          " emit_median_us=",emit_us[len(emit_us)//2]," emit_p95_us=",emit_p95,
          " max_wall_us=",max_us," total_ms=",total_ms," chunk=",stream.buffer.capacity())


def main() raises:
    var args = argv()
    if len(args) == 2:
        if args[1] == "--bursts":
            burst_benchmark(256)
            burst_benchmark(512)
            return
        if args[1] == "--many-small":
            many_marks(1000)
            return
        if args[1] == "--stream-big":
            var sample = points(32,True)
            var stream = SvgStream[CountingSink](CountingSink())
            var start = perf_counter_ns()
            stream.begin_page(800,600)
            for i in range(10_000):
                _ = stream.append_mark(sample,UInt32(i)*UInt32(7919))
            stream.finish_page()
            print("STREAM_BIG bytes=",stream.delivered," ms=",Float64(perf_counter_ns()-start)/1e6)
            return
        if args[1] == "--many":
            many_marks(100_000)
            return
        if args[1] == "--giant":
            giant_mark()
            return
        if args[1] == "--buffered-big":
            benchmark(10_000)
            return
        raise Error("Unknown check mode")
    compatibility()
    resumable_checks()
    failures()
    offsets_exactness()
    for _ in range(3):
        benchmark(1000,False)
        benchmark(1000,True)
    print("PASS streaming SVG contracts")
