"""Paired, warmed headless samples. Keep setup and rendering outside dispatch time."""

from std.ffi import external_call
from std.testing import assert_true
from moxi import Event, TestRenderer
from moxi.event_replay import EventReplay
from fixture import inputs, original, prepare, run
from typed import adapt

comptime REPEATS = 500


struct Sample:
    var elapsed: Int
    var allocations: Int

    def __init__(out self):
        self.elapsed = 0
        self.allocations = 0

    def add(mut self, events: EventReplay, convert: def(Event) thin -> Event) raises:
        var app = prepare()
        var renderer = TestRenderer()
        app.render(renderer)
        for event in events.events:
            var before = external_call["replay_allocations", Int64]()
            var start = external_call["replay_time_ns", Int64]()
            var changed = app.dispatch(convert(event))
            self.elapsed += Int(external_call["replay_time_ns", Int64]() - start)
            assert_true(changed)
            app.render(renderer)
            self.allocations += Int(external_call["replay_allocations", Int64]() - before)

    def means(self, frames: Int) raises -> String:
        assert_true(self.allocations > 0)
        return String(
            Float64(self.elapsed) / Float64(frames), ",",
            Float64(self.allocations) / Float64(frames),
        )


def main() raises:
    var events = inputs()
    _ = run(events, original, live=True)
    print("original_ns,original_allocations,typed_ns,typed_allocations")
    for batch in range(11):
        var baseline = Sample()
        var typed = Sample()
        for i in range(REPEATS):
            if i % 2 == 0:
                baseline.add(events, original)
                typed.add(events, adapt)
            else:
                typed.add(events, adapt)
                baseline.add(events, original)
        if batch > 0:
            var frames = REPEATS * len(events.events)
            print(String(baseline.means(frames), ",", typed.means(frames)))
