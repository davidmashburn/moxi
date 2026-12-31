"""Compare two incrementally checkpointed tiles with one untiled replay."""

from moxi.geometry import Point
from moxi.pixel_tiles import TILE_SIDE
from moxi.raster import RasterImage
from moxi.style import Color


comptime SIDE = TILE_SIDE
comptime SLOTS = 32
comptime PERIOD = 8
comptime PAD = 1
comptime WIDTH = SIDE + 2 * PAD
comptime ABSENT = UInt8(0)
comptime ACTIVE = UInt8(1)
comptime REMOVED = UInt8(2)
comptime LATE = 10


@fieldwise_init
struct Stroke(ImplicitlyCopyable):
    var x0: Int
    var y0: Int
    var x1: Int
    var y1: Int
    var color: Color

    def touches(self, origin: Int) -> Bool:
        return self.x1 >= origin and self.x0 < origin + SIDE

    def steps(self, origin: Int, width: Int) -> Int:
        # Major-axis loop trip count after clipping these integer lines.
        if self.x0 == self.x1:
            return self.y1 - self.y0 + 1
        return min(self.x1, origin + width - 1) - max(self.x0, origin) + 1

    def paint(self, mut image: RasterImage, origin: Int) raises:
        var p = Point(Float32(self.x0 - origin), Float32(self.y0))
        var q = Point(Float32(self.x1 - origin), Float32(self.y1))
        if not image.stroke_line(p, q, self.color):
            raise Error("Rejected synthetic line")


def stroke(key: Int) -> Stroke:
    # One immutable recipe per ID. All lines are integer, axis-aligned
    # and one pixel wide. Every group has two lines across the seam.
    var group = (key - 1) // 4
    var slot = (key - 1) % 4
    var alpha = Float32(128) / 255
    if slot == 0 or slot == 3:
        var y = 8 + group * 6 + slot
        return Stroke(8, y, 120, y, Color(1, 0, 0, alpha))
    var x = 16 + group * 6 if slot == 1 else 80 + group * 5
    return Stroke(x, 5, x, 56, Color(0, 0, 1, alpha))


struct Work(Movable):
    var checks: Int
    var draws: Int
    var copies: Int
    var steps: Int

    def __init__(out self):
        self.checks = 0
        self.draws = 0
        self.copies = 0
        self.steps = 0


def transfer(mut dest: RasterImage, src: RasterImage, mut work: Work):
    for i in range(len(src.pixels)):
        dest.pixels[i] = src.pixels[i]
    work.copies += 1


struct Tile(Movable):
    var origin: Int
    var head: Int
    var live: RasterImage
    var snapshots: List[RasterImage]

    def __init__(out self, origin: Int):
        self.origin = origin
        self.head = 0
        self.live = RasterImage(WIDTH, SIDE)
        self.snapshots = List[RasterImage]()
        for _ in range(1, SLOTS // PERIOD):
            self.snapshots.append(RasterImage(WIDTH, SIDE))

    def refresh(mut self, key: Int, state: List[UInt8], mut work: Work) raises:
        if not stroke(key).touches(self.origin):
            return
        var start = self.head
        if key <= self.head:
            # An insertion or removal invalidates every prefix including
            # this key. Restore the last strictly earlier prefix.
            start = ((key - 1) // PERIOD) * PERIOD
            if start == 0:
                self.live.reset(WIDTH, SIDE)
                work.copies += 1
            else:
                transfer(self.live, self.snapshots[start // PERIOD - 1], work)
        self.head = max(self.head, key)
        for k in range(start + 1, self.head + 1):
            work.checks += 1
            if state[k - 1] == ACTIVE:
                var line = stroke(k)
                if line.touches(self.origin):
                    line.paint(self.live, self.origin - PAD)
                    work.draws += 1
                    work.steps += line.steps(self.origin - PAD, WIDTH)
            if k % PERIOD == 0 and k < SLOTS:
                transfer(self.snapshots[k // PERIOD - 1], self.live, work)

    def bytes(self) -> Int:
        var n = len(self.live.pixels)
        for snapshot in self.snapshots:
            n += len(snapshot.pixels)
        return n

    def stale(self, state: List[UInt8]) raises -> RasterImage:
        # Negative control. Restore a real cached prefix that omits ID 10.
        comptime THROUGH = 16
        var image = self.snapshots[THROUGH // PERIOD - 1].copy()
        for k in range(THROUGH + 1, self.head + 1):
            if state[k - 1] == ACTIVE and stroke(k).touches(self.origin):
                stroke(k).paint(image, self.origin - PAD)
        return image^

    def verify(self, full: RasterImage) raises:
        if differences(self.live, self.origin, full):
            raise Error("Checkpoint diverged from full replay")


def differences(tile: RasterImage, origin: Int, full: RasterImage) -> Int:
    var count = 0
    for y in range(SIDE):
        for x in range(SIDE):
            var local = 4 * (y * WIDTH + x + PAD)
            var global_index = 4 * (y * 2 * SIDE + x + origin)
            for channel in range(4):
                if tile.pixels[local + channel] != full.pixels[global_index + channel]:
                    count += 1
                    break
    return count


def replay(events: List[Int]) raises -> RasterImage:
    # Independent membership oracle. Positive IDs add, negative IDs undo.
    var image = RasterImage(2 * SIDE, SIDE)
    for key in range(1, SLOTS + 1):
        if key in events and -key not in events:
            stroke(key).paint(image, 0)
    return image^


def trial(events: List[Int], report: Bool) raises -> RasterImage:
    var left = Tile(0)
    var right = Tile(SIDE)
    var state = List[UInt8](length=SLOTS, fill=ABSENT)
    var seen = List[Int]()
    var checks = 0
    var draws = 0
    var copies = 0
    var worst = 0
    var full_count = 0
    var full_steps = 0
    var steps = 0
    var max_steps = 0
    for event in events:
        var key = abs(event)
        if key < 1 or key > SLOTS:
            raise Error("Unknown ID")
        var before = state[key - 1]
        var after = REMOVED if event < 0 or before == REMOVED else ACTIVE
        state[key - 1] = after
        var late = report and key == LATE and before == ABSENT
        var old = RasterImage()
        if late:
            old = left.stale(state)
        var work = Work()
        if (before == ACTIVE) != (after == ACTIVE):
            left.refresh(key, state, work)
            right.refresh(key, state, work)
        if late:
            print("Late ID checks/draws/copies/steps", work.checks, work.draws, work.copies, work.steps)
            if work.checks != 24 or work.draws != 18:
                raise Error("Late insertion did not reuse prefix 8")
        if report and event == -1 and before == ACTIVE:
            print("Undo first checks/draws/copies/steps", work.checks, work.draws, work.copies, work.steps)
            if work.checks != 64 or work.draws != 46:
                raise Error("Missing full invalidation")
        if before == after and (work.checks or work.draws or work.copies):
            raise Error("Duplicate changed the cache")
        seen.append(event)
        var full = replay(seen)
        left.verify(full)
        right.verify(full)
        if late:
            # Keeping a cached prefix through ID 16 omits the late line.
            # Appending the omitted line at the top still paints out of order.
            var lost = differences(old, 0, full)
            stroke(key).paint(old, -PAD)
            var reordered = differences(old, 0, full)
            print("Wrong pixels omission/append", lost, reordered)
            if lost != 52 or reordered != 11:
                raise Error("Expected visible checkpoint failure")
        for id in range(1, SLOTS + 1):
            if id in seen and -id not in seen:
                full_count += 1
                full_steps += stroke(id).steps(0, 2 * SIDE)
        steps += work.steps
        max_steps = max(max_steps, work.steps)
        checks += work.checks
        draws += work.draws
        copies += work.copies
        worst = max(worst, work.draws)
    print("Forward" if report else "Reverse", "events/checks/tile draws/worst/buffer writes/full draws",
          len(events), checks, draws, worst, copies, full_count)
    print("Steps cached/full/worst cached", steps, full_steps, max_steps)
    print("Retained pixel bytes/state bytes", left.bytes() + right.bytes(), len(state))
    return replay(events)


def main() raises:
    var unpadded = RasterImage(SIDE, SIDE)
    stroke(1).paint(unpadded, 0)
    var full = replay([1])
    var seam = unpadded.pixels[4 * (8 * SIDE + SIDE - 1) + 3]
    var expected = full.pixels[4 * (8 * 2 * SIDE + SIDE - 1) + 3]
    print("Seam alpha unpadded/full", seam, expected)
    if seam != 64 or expected != 128:
        raise Error("Expected false endpoint")
    var stream = List[Int]()
    for id in range(1, SLOTS + 1):
        if id != LATE:
            stream.append(id)
    for action in [LATE, LATE, -1, -1, 1, -17, -LATE]:
        stream.append(action)
    var backwards = List[Int]()
    for i in range(len(stream)):
        backwards.append(stream[len(stream) - i - 1])
    var a = trial(stream, True)
    var b = trial(backwards, False)
    if a.pixels != b.pixels:
        raise Error("Delivery order changed final pixels")
