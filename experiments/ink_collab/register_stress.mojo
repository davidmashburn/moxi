"""Compare the replicated register with exact sets of observed paint events."""

from register import Register

comptime WRITERS = 3
comptime STEPS = 54
comptime RUNS = 32
comptime COLORS = 3
comptime PAINTS = 4
comptime UNDO_LIMIT = 6
comptime ACTIONS = 10


@fieldwise_init
struct Random:
    var seed: Int

    def pick(mut self, limit: Int) -> Int:
        self.seed = self.seed * 48271 % 2147483647
        return self.seed % limit


@fieldwise_init
struct Event(ImplicitlyCopyable):
    var writer: Int
    var label: String
    var observed: Int
    var rgb: Int


struct Seen(ImplicitlyCopyable):
    # Each bit identifies a particular paint by its position in the test
    # schedule. The oracle never reads replicated records or writer clocks.
    var paints: Int
    var removed: Int

    def __init__(out self):
        self.paints = 0
        self.removed = 0

    def merge(mut self, peer: Self):
        self.paints |= peer.paints
        self.removed |= peer.removed

    def withdraw(mut self, writer: Int, events: List[Event]) -> Bool:
        for offset in range(len(events)):
            var i = len(events) - 1 - offset
            if events[i].writer == writer and not (self.removed & (1 << i)):
                self.removed |= 1 << i
                return True
        return False

    def check(self, reg: Register, events: List[Event]) raises:
        var live = self.paints & ~self.removed
        var blocked = 0
        for i in range(len(events)):
            if live & (1 << i):
                blocked |= events[i].observed
        var expected = live & ~blocked
        var actual = reg.visible()
        var count = 0
        for i in range(len(events)):
            if expected & (1 << i):
                count += 1
                if events[i].label not in actual or reg.color(events[i].label) != events[i].rgb:
                    raise Error(String("Missing paint ", events[i].label))
        if len(actual) != count:
            raise Error(String("Expected ", count, " visible paints, got ", len(actual)))


@no_inline
def run(seed: Int) raises -> Int:
    var rng = Random(seed)
    var docs = List[Register]()
    var states = List[Seen]()
    var numbers = List[Int]()
    var events = List[Event]()
    var sent = List[List[UInt8]]()
    var references = List[Seen]()
    var peak = 0
    for i in range(WRITERS):
        docs.append(Register(i + 1))
        states.append(Seen())
        numbers.append(0)
    for step in range(STEPS):
        var i = rng.pick(WRITERS)
        var action = rng.pick(ACTIONS)
        try:
            if step < WRITERS or action < PAINTS:
                if step < WRITERS:
                    i = step
                var rgb = rng.pick(COLORS)
                docs[i].paint(rgb)
                numbers[i] += 1
                var id = String(i + 1, "/", numbers[i])
                var seen = states[i].paints
                states[i].paints |= 1 << len(events)
                events.append(Event(i, id, seen, rgb))
            elif action < UNDO_LIMIT:
                if docs[i].undo() != states[i].withdraw(i, events):
                    raise Error("Wrong local withdrawal outcome")
            else:
                var ix = rng.pick(len(sent))
                docs[i].receive(sent[ix])
                states[i].merge(references[ix])
                states[i].check(docs[i], events)
                docs[i].receive(sent[ix])
            states[i].check(docs[i], events)
            sent.append(docs[i].update())
            references.append(states[i])
            peak = max(peak, len(sent[len(sent) - 1]))
        except err:
            raise Error(String("Seed ", seed, " step ", step, " actor ", i + 1, " ", err))
    var late = Register(WRITERS + 1)
    var combined = Seen()
    for offset in range(len(sent)):
        var i = len(sent) - offset - 1
        late.receive(sent[i])
        combined.merge(references[i])
        combined.check(late, events)
    var merged = late.update()
    for i in range(WRITERS):
        docs[i].receive(merged)
        combined.check(docs[i], events)
    var reopened = Register(WRITERS + 2)
    reopened.receive(merged)
    combined.check(reopened, events)
    if reopened.undo():
        raise Error("A new writer withdrew another artist's paint")
    return max(peak, len(merged))


def main() raises:
    var peak = 0
    for i in range(RUNS):
        peak = max(peak, run(i + 1))
    print("PASS exact-history oracle", RUNS, "schedules", STEPS, "steps, largest update bytes", peak)
