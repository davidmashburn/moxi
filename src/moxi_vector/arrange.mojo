"""Align or distribute a measured selection. Author geometry stays in place."""
from .pick import InkSweep, checked_mark_hit, sweep_bounds
from .studio import Studio, AxisPlacement
from .visibility import InkBounds

# The current command is synchronous. Bound both scratch arrays and the cost
# of refreshing pressure-mark bounds. Curves already carry measured bounds.
comptime MAX_GAP_UNITS = 256
comptime MAX_ARRANGE = 65536
comptime MAX_ARRANGE_POINTS = 524288


@fieldwise_init
struct Alignment(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime START = Self(0)
    comptime CENTER = Self(1)
    comptime END = Self(2)
    comptime CENTERS = Self(3)
    comptime GAPS = Self(4)


@fieldwise_init
struct Span(ImplicitlyCopyable):
    var lo: Float64
    var hi: Float64

    def center(self) -> Float64:
        return (self.lo+self.hi)/2

    def anchor(self, kind: Alignment) -> Float64:
        if kind == Alignment.START:
            return self.lo
        if kind == Alignment.END:
            return self.hi
        return self.center()


def span(box: InkBounds, vertical: Bool) -> Span:
    return Span(box.y0,box.y1) if vertical else Span(box.x0,box.x1)


def ordered(spans: List[Span]) -> List[Int]:
    """Stable merge by center. Equal centers retain original paint order."""
    var n = len(spans)
    var order = List[Int](capacity=n)
    for i in range(n):
        order.append(i)
    var scratch = order.copy()
    var width = 1
    while width < n:
        var start = 0
        while start < n:
            var mid = min(start+width,n)
            var stop = min(mid+width,n)
            var a = start
            var b = mid
            for pos in range(start,stop):
                if b == stop or (a < mid and spans[order[a]].center() <= spans[order[b]].center()):
                    scratch[pos] = order[a]
                    a += 1
                else:
                    scratch[pos] = order[b]
                    b += 1
            start = stop
        swap(order,scratch)
        width *= 2
    return order^


def pick_key(studio: Studio, slots: List[Int], sweep: InkSweep) raises -> Int:
    """Topmost selected hit. Reject excessive work instead of picking through it."""
    if not 1 <= len(slots) <= MAX_ARRANGE or not sweep.valid():
        raise Error("Invalid key selection")
    var area = sweep_bounds(sweep)
    var budget = MAX_ARRANGE_POINTS
    for i in range(len(slots)-1,-1,-1):
        var slot = slots[i]
        if not studio.can_touch(slot):
            raise Error("Stale selection")
        ref mark = studio.marks[slot]
        if mark.curve >= 0:
            if not studio.bounds(slot).overlaps(area):
                continue
            budget -= studio.curve_info[Int(mark.curve)].sample_count()
        else:
            budget -= len(mark.points)
        if budget < 0:
            raise Error("Key hit budget exceeded")
        if checked_mark_hit(studio,slot,sweep):
            return slot
    return -1


def fixed_spacing(spans: List[Span], anchor: Int, gap: Int, mut deltas: List[Float64]):
    var order = ordered(spans)
    var pivot = 0
    while order[pivot] != anchor:
        pivot += 1
    var edge = spans[anchor].hi
    for i in range(pivot+1,len(order)):
        var at = order[i]
        deltas[at] = edge+Float64(gap)-spans[at].lo
        edge = spans[at].hi+deltas[at]
    edge = spans[anchor].lo
    for i in range(pivot-1,-1,-1):
        var at = order[i]
        deltas[at] = edge-Float64(gap)-spans[at].hi
        edge = spans[at].lo+deltas[at]


def arrange(studio: Studio, slots: List[Int], kind: Alignment, vertical: Bool,
            page: InkBounds = InkBounds.empty(), key: Int = -1,
            gap_units: Int = 0) raises -> List[AxisPlacement]:
    var n = len(slots)
    var distribute = kind == Alignment.CENTERS or kind == Alignment.GAPS
    if (not 1 <= n <= MAX_ARRANGE or not 0 <= kind.value <= Alignment.GAPS.value
            or (distribute and n < (2 if key >= 0 else 3))
            or key < -1 or (key >= 0 and (kind == Alignment.CENTERS or page.valid()))
            or not 0 <= gap_units <= MAX_GAP_UNITS
            or (page != InkBounds.empty() and not page.valid())):
        raise Error("Invalid arrangement")
    var spans = List[Span](capacity=n)
    var bounds = InkBounds.empty()
    var total = Float64(0)
    var points = 0
    var anchor = -1
    var previous = -1
    for slot in slots:
        if slot <= previous or not studio.can_touch(slot):
            raise Error("Ineligible arrangement slot")
        if slot == key:
            anchor = len(spans)
        previous = slot
        points += len(studio.marks[slot].points)
        if points > MAX_ARRANGE_POINTS:
            raise Error("Selection exceeds interactive point budget")
        var box = studio.bounds(slot)
        if not box.valid():
            raise Error("Missing mark bounds")
        bounds = bounds.union(box)
        var s = span(box,vertical)
        total += s.hi-s.lo
        spans.append(s)
    var reference = span(page if page.valid() else bounds,vertical)
    if key >= 0:
        if anchor < 0:
            raise Error("Key is outside the selection")
        reference = spans[anchor]
    var deltas = List[Float64](capacity=n)
    for i in range(n):
        deltas.append(0 if distribute else reference.anchor(kind)-spans[i].anchor(kind))
    if distribute and key >= 0:
        fixed_spacing(spans,anchor,gap_units,deltas)
    elif distribute:
        var order = ordered(spans)
        var first = spans[order[0]]
        var last = spans[order[n-1]]
        # On the page, place the two outer painted edges at the margins.
        # Within the set, leave both outer objects where the artist put them.
        var left = reference.lo if page.valid() else first.lo
        var right = reference.hi if page.valid() else last.hi
        var start = left+(first.hi-first.lo)/2
        var stop = right-(last.hi-last.lo)/2
        var gap = (right-left-total)/Float64(n-1)
        var step = (stop-start)/Float64(n-1)
        var edge = left
        var prior = start
        for i in range(n):
            var at = order[i]
            var s = spans[at]
            if i == 0:
                deltas[at] = left-s.lo
            elif i == n-1:
                deltas[at] = right-s.hi
            elif kind == Alignment.GAPS:
                deltas[at] = edge-s.lo
            else:
                deltas[at] = start+Float64(i)*step-s.center()
            # Very unequal overlapping widths can require crossing centers.
            # Re-sorting that result would move the same objects again.
            var next = s.center()+deltas[at]
            if i and (next < prior or (next == prior and order[i-1] > at)):
                raise Error("Insufficient room to preserve object order")
            prior = next
            edge += (s.hi-s.lo)+gap
    var result = List[AxisPlacement]()
    for i in range(n):
        var offset = studio.offset(slots[i])
        var current = offset.y if vertical else offset.x
        var value = current+deltas[i]
        # Bounds have tiny outward FP guards. Do not create undo entries
        # for differences below a few ulps of the measured coordinate.
        var tolerance = 4e-15*max(1.0,abs(spans[i].lo),abs(spans[i].hi))
        if abs(deltas[i]) > tolerance and value != current:
            result.append(AxisPlacement(slots[i],value))
    return result^
