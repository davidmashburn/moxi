"""Four fixed group IDs. A merged parent map can contain cycles."""

from std.collections import List
from ymo.any import any_int
from ymo.binary import bytes_equal
from ymo.doc import Doc

comptime LAYERS = "ink.layers"
comptime ROOT = 0
comptime A = 1
comptime B = 2
comptime C = 3
comptime D = 4
comptime COUNT = 4
comptime HIDDEN = -1


def move(mut doc: Doc, child: Int, parent: Int) raises:
    doc.map_set(String("parent/", child), any_int(parent))


def requested(doc: Doc, child: Int) raises -> Int:
    var key = String("parent/", child)
    return doc.map_get(key).number if doc.map_has(key) else ROOT


def would_cycle(parents: List[Int], child: Int, var ancestor: Int) raises -> Bool:
    for _ in range(COUNT + 1):
        if ancestor == ROOT:
            return False
        if ancestor == child:
            return True
        ancestor = parents[ancestor]
    raise Error("Ancestor walk exceeded fixed group count")


def project(wanted: List[Int]) raises -> List[Int]:
    # Start flat. Each live child gets one slot, considered in stable ID
    # order. Only install an edge when its parent exists and is safe.
    var parents: List[Int] = [ROOT]
    for child in range(1, COUNT + 1):
        parents.append(HIDDEN if wanted[child] == HIDDEN else ROOT)
    for child in range(1, COUNT + 1):
        var parent = wanted[child]
        if parent <= ROOT or parent > COUNT or parents[parent] == HIDDEN:
            continue
        if not would_cycle(parents, child, parent):
            parents[child] = parent
    return parents^


def view(doc: Doc) raises -> List[Int]:
    var wanted: List[Int] = [ROOT]
    for child in range(1, COUNT + 1):
        var deleted = doc.map_has(String("deleted/", child))
        wanted.append(HIDDEN if deleted else requested(doc, child))
    return project(wanted)


def children(parents: List[Int], parent: Int) -> List[Int]:
    var result = List[Int]()
    for child in range(1, COUNT + 1):
        if parents[child] == parent:
            result.append(child)
    return result^


def check_cycle(doc: Doc) raises:
    if requested(doc, A) != B or requested(doc, B) != A:
        raise Error("Expected a cycle in the merged map")
    var before = doc.encode_update()
    var parents = view(doc)
    if parents != [ROOT, B, ROOT, D, ROOT] or children(parents, ROOT) != [B, D]:
        raise Error("Wrong cycle fallback, sibling order or independent move")
    if not bytes_equal(before, doc.encode_update()):
        raise Error("Projection wrote back a repair")


def concurrent_moves() raises:
    var first = Doc(1, LAYERS, "map")
    var second = Doc(2, LAYERS, "map")
    var third = Doc(3, LAYERS, "map")
    move(first, A, B)
    move(second, B, A)
    move(third, C, D)
    if view(first)[A] != B or view(second)[B] != A:
        raise Error("Both offline moves should be legal")
    var x = first.encode_update()
    var y = second.encode_update()
    var z = third.encode_update()
    first.apply_update(y)
    if view(first) != [ROOT, B, ROOT, ROOT, ROOT] or requested(first, B) != A:
        raise Error("Two-group cycle did not retain the suppressed intent")
    first.apply_update(z)
    second.apply_update(z)
    second.apply_update(x)
    third.apply_update(y)
    third.apply_update(x)
    third.apply_update(y)
    check_cycle(first)
    check_cycle(second)
    check_cycle(third)

    # Releasing the winning edge should expose the original blocked move.
    move(first, A, ROOT)
    second.apply_update(first.encode_update())
    second.apply_update(x)
    second.apply_update(y)
    if view(second) != [ROOT, ROOT, A, D, ROOT] or view(first) != view(second):
        raise Error("Blocked move did not reappear after release and stale retries")


def delete_vs_move() raises:
    var first = Doc(1, LAYERS, "map")
    var second = Doc(2, LAYERS, "map")
    move(first, A, B)
    second.apply_update(first.encode_update())
    first.map_set(String("deleted/", B), any_int(1))
    move(second, B, D)
    var x = first.encode_update()
    var y = second.encode_update()
    first.apply_update(y)
    second.apply_update(x)
    second.apply_update(y)
    if view(first) != [ROOT, ROOT, HIDDEN, ROOT, ROOT] or view(first) != view(second):
        raise Error("Deleted group resurfaced or swallowed its live child")
    if requested(first, B) != D or requested(second, A) != B:
        raise Error("Hiding a group erased a move")


def exhaustive() raises:
    # Every slot is either hidden, at root, or points to any of four IDs.
    for code in range(6 * 6 * 6 * 6):
        var remaining = code
        var wanted: List[Int] = [ROOT]
        for _ in range(COUNT):
            wanted.append(remaining % 6 - 1)
            remaining //= 6
        var parents = project(wanted)
        # Traverse from root independently of the projection's ancestor walk.
        var pending: List[Int] = [ROOT]
        var seen = 0
        while len(pending):
            var parent = pending.pop()
            for child in children(parents, parent):
                if seen & (1 << child):
                    raise Error("Group visited twice")
                seen |= 1 << child
                pending.append(child)
        for child in range(1, COUNT + 1):
            if Bool(seen & (1 << child)) != (wanted[child] != HIDDEN):
                raise Error(String("Unreachable or hidden group in case ", code))


def main() raises:
    concurrent_moves()
    delete_vs_move()
    exhaustive()
    print("Layer checks passed: cycle, independent move, retry, release, delete and 1296 projections")
