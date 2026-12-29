"""Bound the error of a small piecewise linear pressure profile."""
from .widths import WidthStamp, WIDTH_LIMIT

comptime MAX_KNOTS = 62
comptime UNIT = 65535
comptime TOLERANCE = 0.005


def code(value: Float64) -> Int:
    return Int(value*Float64(UNIT)+0.5)


def _value(profile: WidthStamp, right: Int, t: Float64) -> Float64:
    var left = profile.positions[right-1]
    var u = (t-left)/(profile.positions[right]-left)
    return (1-u)*profile.levels[right-1]+u*profile.levels[right]


def _insert(mut result: WidthStamp, source: WidthStamp, i: Int) raises:
    var t = Float64(code(source.positions[i]))/Float64(UNIT)
    var level = Float64(max(1,code(source.levels[i])))/Float64(UNIT)
    var j = 0
    while j < len(result.positions) and result.positions[j] < t:
        j += 1
    if j < len(result.positions) and result.positions[j] == t:
        raise Error("Width change too close to another knot")
    result.positions.insert(j,t)
    result.levels.insert(j,level)


def compact(source: WidthStamp) raises -> WidthStamp:
    """Fit a normalized envelope, retaining endpoints and a full-width peak."""
    var n = len(source.positions)
    if (not 2 <= n <= WIDTH_LIMIT or n != len(source.levels)
            or source.positions[0] != 0 or source.positions[n-1] != 1):
        raise Error("Invalid profile")
    var peak = 0
    for i in range(n):
        if (not 0.0 < source.levels[i] <= 1.0
                or (i and not source.positions[i] > source.positions[i-1])):
            raise Error("Invalid pressure knot")
        if source.levels[i] > source.levels[peak]:
            peak = i
    if source.levels[peak] != 1:
        raise Error("Missing pressure peak")
    var result = WidthStamp()
    _insert(result,source,0)
    if peak and peak != n-1:
        _insert(result,source,peak)
    _insert(result,source,n-1)
    # Finish one interval at a time. A new quantized knot can only split
    # the current interval, so no later decision can disturb a fitted prefix.
    var first = 1
    var segment = 1
    while segment < len(result.positions):
        var worst = Float64(TOLERANCE)
        var split = -1
        var i = first
        while i < n-1 and source.positions[i] <= result.positions[segment]:
            var error = abs(_value(result,segment,source.positions[i])-source.levels[i])
            if error > worst:
                worst = error
                split = i
            i += 1
        if split < 0:
            first = i
            segment += 1
        elif len(result.positions) == MAX_KNOTS:
            raise Error("Profile too complex")
        else:
            _insert(result,source,split)
    # Between any two consecutive knots of the union the difference is
    # linear. Also check the shifted knots introduced by rounding distance.
    var right = 1
    for i in range(len(result.positions)):
        var t = result.positions[i]
        while source.positions[right] < t:
            right += 1
        if abs(_value(source,right,t)-result.levels[i]) > TOLERANCE:
            raise Error("Width change too steep")
    return result^
