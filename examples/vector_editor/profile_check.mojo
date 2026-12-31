"""Local width profiles must be bounded, portable and independent of artwork."""
from std.time import perf_counter_ns
from moxi.host_preferences import preference_checksum
from moxi_vector.wire import append_unsigned as _put
from moxi_vector.ink import InkVertex
from moxi_vector.widths import WidthStamp, WIDTH_LIMIT
from moxi_vector.profile_fit import MAX_KNOTS, TOLERANCE
import profile_wire as wire


def reject(data: List[UInt8]):
    var rejected = False
    try:
        _ = wire.decode(data)
    except:
        rejected = True
    assert rejected


def refuse(source: WidthStamp):
    var rejected = False
    try:
        _ = wire.encode(source)
    except:
        rejected = True
    assert rejected


def damage(var data: List[UInt8], offset: Int, value: UInt8):
    data[offset] = value
    # Keep the checksum valid to exercise structural validation.
    for _ in range(4):
        _ = data.pop()
    _put(data,UInt64(preference_checksum(data,len(data))),4)
    reject(data)


def check_wire() raises:
    var points = List[InkVertex]()
    points.append(InkVertex(500,300,1))
    points.append(InkVertex(500,300,2))
    points.append(InkVertex(500,303,8))
    points.append(InkVertex(504,303,1))
    var original = WidthStamp()
    original.capture(points)
    var data = wire.encode(original)
    var saved = wire.decode(data)
    assert len(data) == 18 and saved.positions[0] == 0 and saved.positions[2] == 1
    assert abs(saved.positions[1]-Float64(3)/7) < 0.00001
    assert abs(saved.levels[0]-0.25) < 0.00001 and saved.levels[1] == 1
    assert abs(saved.levels[2]-0.125) < 0.00001
    var target = List[InkVertex]()
    for x in [0,4,7]:
        target.append(InkVertex(Float64(x),0,24))
    var reversed = saved.fit(target,50,True)
    assert abs(reversed[0]-1.5) < 0.001 and abs(reversed[1]-12) < 0.001
    assert abs(reversed[2]-3) < 0.001
    assert wire.encode(saved) == data
    var prefix = List[UInt8]()
    for i in range(len(data)):
        reject(prefix)
        prefix.append(data[i])
        var corrupt = data.copy()
        corrupt[i] ^= 1
        reject(corrupt)
    prefix.append(0)
    reject(prefix)
    damage(data.copy(),0,99)
    damage(data.copy(),1,4)
    damage(data.copy(),2,1)
    damage(data.copy(),5,0)  # First width is 0x4000.
    damage(data.copy(),8,250)
    damage(data.copy(),10,254)
    var duplicate = data.copy()
    duplicate[6] = 0
    damage(duplicate^,7,0)
    # Distance rounding moves this peak slightly to the left. The original
    # knots still match, but the saved knot now sits partway up a steep edge.
    var steep = WidthStamp()
    steep.positions = [0.0,Float64(32766)/65535,0.499995,1.0]
    steep.levels = [0.25,0.25,1.0,1.0]
    refuse(steep)
    original.positions[1] = 0.000001
    refuse(original)
    original.positions[1] = 0
    refuse(original)
    original.positions[1] = 0.5
    original.levels[1] = 0.9
    refuse(original)
    original.levels[1] = 1
    original.levels[0] = 0
    refuse(original)
    _ = original.positions.pop()
    refuse(original)


def wave(knots: Int) raises -> WidthStamp:
    var points = List[InkVertex](capacity=WIDTH_LIMIT)
    for i in range(WIDTH_LIMIT):
        var t = Float64(i*(knots-1))/Float64(WIDTH_LIMIT-1)
        var u = t-Float64(Int(t))
        var w = 1+9*(u if Int(t)%2 else 1-u)
        points.append(InkVertex(Float64(i),0,w))
    var stamp = WidthStamp()
    stamp.capture(points)
    return stamp^


def main() raises:
    check_wire()
    var accepted = wave(MAX_KNOTS)
    var refused = wave(MAX_KNOTS+1)
    var data = wire.encode(accepted)
    var profile = wire.decode(data)
    assert len(data) == 254 and len(profile.levels) == MAX_KNOTS
    # Evaluate both ways on the union of piecewise linear breakpoints.
    for reverse in range(2):
        ref a = accepted if reverse else profile
        ref b = profile if reverse else accepted
        var samples = List[InkVertex]()
        for t in a.positions:
            samples.append(InkVertex(t,0,1))
        var values = b.fit(samples,100,False)
        for i in range(len(values)):
            assert abs(values[i]-a.levels[i]) <= TOLERANCE
    refuse(refused)
    var total = 0
    for _ in range(9):
        var before = perf_counter_ns()
        total += len(wire.encode(accepted))
        var elapsed = perf_counter_ns()-before
        before = perf_counter_ns()
        refuse(refused)
        print("profile fit ns saved",elapsed,"refused",perf_counter_ns()-before)
    assert total == 9*254
    print("Passed pressure knots, rounding, corruption, reversal and full-length profile limits")
