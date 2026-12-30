"""Stable intra-layer stacking. Positions refer to the layer's paint slots."""
from std.collections import List

comptime STACK_LIMIT = 65536
comptime STACK_HISTORY_WORDS = 4*1024*1024


@fieldwise_init
struct Depth(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime BACK = Self(0)
    comptime LOWER = Self(1)
    comptime RAISE = Self(2)
    comptime FRONT = Self(3)


@fieldwise_init
struct StackEdit(Movable):
    var layer: Int
    # Each cycle lists destinations in source order. Complement the last
    # ordinal so even a cycle ending in position zero has a terminator.
    var cycles: List[Int32]

    def cost(self) -> Int:
        return self.cycles.capacity()+16


def _target(depth: Depth, rank: Int, index: Int, others: Int) -> Int:
    if depth == Depth.BACK:
        return index
    if depth == Depth.FRONT:
        return others+index
    if depth == Depth.LOWER:
        return max(index,rank-1)
    return min(others+index,rank+1)


def plan_stack(layer: Int, visible: List[Int], mut ranks: List[Int], depth: Depth) -> StackEdit:
    """Map visible rank to destination rank, then retain only nontrivial cycles.

    The selected and unselected streams both stay in order. Ranks double as
    the output selection for a subsequent command on exactly the same marks.
    """
    var n = len(visible)
    var k = len(ranks)
    var dest = List[Int](capacity=n)
    var selected = 0
    var next_selected = 0
    var other = 0
    var changed = 0
    for i in range(n):
        var target: Int
        if selected < k and i == ranks[selected]:
            target = _target(depth,i,selected,n-k)
            selected += 1
        else:
            # Derive the next reserved destination from the source ranks.
            while next_selected < k:
                var reserved = _target(depth,ranks[next_selected],next_selected,n-k)
                if reserved != other:
                    break
                next_selected += 1
                other += 1
            target = other
            other += 1
        dest.append(target)
        if target != i:
            changed += 1
    for i in range(k):
        ranks[i] = dest[ranks[i]]
    var cycles = List[Int32](capacity=changed)
    for i in range(n):
        var j = i
        while dest[j] != j:
            var following = dest[j]
            dest[j] = j
            cycles.append(Int32(-1-visible[j] if following == i else visible[j]))
            j = following
    return StackEdit(layer,cycles^)
