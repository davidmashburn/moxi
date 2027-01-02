"""Shared alpha-weighted kernels for layer adjustments and local strokes."""

comptime FOCUS_RADIUS = 2
# Even the largest window sums at most 33*33*255*255 per channel.
comptime ColorSum = SIMD[DType.int32,4]


def weighted(color: UInt32) -> ColorSum:
    var a = Int32(color & 255)
    return ColorSum(Int32(color >> 24)*a,Int32((color >> 16) & 255)*a,
                    Int32((color >> 8) & 255)*a,a)


def filter_color[dtype: DType](old: UInt32, total: SIMD[dtype,4], count: Int, weight: Int,
                               locked: Bool, sharpen: Int) -> UInt32:
    var alpha = Int(old & 255)
    # All sums are nonnegative. Unsigned division on the weighted
    # sums gives floor rounding without signed remainder correction.
    var mass = UInt64(total[3])
    if not weight or not mass or (not alpha and (locked or sharpen)):
        return old
    var target = alpha if locked or sharpen else Int((mass+UInt64(count//2))//UInt64(count))
    var divisor = alpha*(255-weight)+target*weight
    var result = UInt32(target if weight == 255 else (divisor+127)//255)
    if not result:
        return old & 0xFFFFFF00
    comptime for c in range(3):
        var shift = UInt32(24-8*c)
        var before = Int((old >> shift) & 255)
        var mean = Int((UInt64(total[c])+mass//2)//mass)
        var after = mean
        if sharpen:
            after = min(255,max(0,before*100+(before-mean)*sharpen+50)//100)
        # Interpolate in premultiplied space so an invisible pixel's
        # hidden RGB never tints its newly visible neighbors.
        var value = after
        if weight < 255 and alpha:
            value = (before*alpha*(255-weight)+after*target*weight+divisor//2)//divisor
        result |= UInt32(value) << shift
    return result
