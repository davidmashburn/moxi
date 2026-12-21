"""A fixed, synthetic probe session. All replay effects stay in a new journal."""

from std.ffi import external_call
from std.testing import assert_equal, assert_true
from moxi.event import Event
from moxi.event_replay import EventReplay, event_replay_from_json
from moxi.frame import FramePacket
from model import Scratchpad
from ymo.journal import Journal
from panel import Panel, headless, IDLE, PROPOSE, REJECT, SET_SEVEN, ACCEPT, REOPEN, RESET

comptime SESSION = '{"version":2,"seed":[1,2,3,4,5],"viewport":[840,600],"evaluation":"inline"}'


def _read(path: String) raises -> String:
    with open(path, "r") as source:
        return source.read()


def _write(path: String, data: String) raises:
    with open(path, "w") as dest:
        dest.write(data)


def _row(action: Int, app: Scratchpad, packet: FramePacket) raises -> String:
    return String(
        '{"action":', action, ',"effects":[', app.events,
        '],"snapshot":', app.observe(packet.semantics),
        ',"frame":', headless(packet).checksum(), '}\n',
    )


struct ProbeTrace:
    var inputs: EventReplay
    var results: String

    def __init__(out self):
        self.inputs = EventReplay()
        self.results = ""

    def record(
        mut self, event: Event, action: Int, mut app: Scratchpad, packet: FramePacket
    ) raises:
        self.inputs.append(event)
        self.results += _row(action, app, packet)
        app.events = ""

    def save(self, dir: String) raises:
        _write(dir + "/session.json", SESSION)
        _write(dir + "/events.json", self.inputs.to_json())
        _write(dir + "/observations.jsonl", self.results)


def _reserve(var path: String) raises:
    # C11 exclusive create also refuses dangling symlinks. Mojo 1.1's
    # standard open does not support exclusive mode. Use a private directory.
    if "\0" in path or path == ":memory:" or path.startswith("file:"):
        raise Error("replay requires a new journal path")
    var mode = String("wx")
    var handle = external_call["fopen", Int](
        path.as_c_string_span().ptr(), mode.as_c_string_span().ptr()
    )
    if handle == 0:
        raise Error("replay requires a new journal path")
    if external_call["fclose", Int32](handle) != 0:
        raise Error("could not close reserved journal")


def replay(dir: String, db: String) raises:
    assert_equal(_read(dir + "/session.json"), SESSION)
    var recorded = event_replay_from_json(_read(dir + "/events.json"))
    var rows = _read(dir + "/observations.jsonl")
    var expected = rows.split("\n")
    var actions = [IDLE, PROPOSE, REJECT, PROPOSE, SET_SEVEN, ACCEPT, PROPOSE, ACCEPT, REOPEN, RESET]
    assert_equal(len(recorded.events), len(actions), "incomplete probe session")
    assert_equal(String(expected[len(expected) - 1]), "")
    assert_equal(len(recorded.events) + 1, len(expected))
    _reserve(db)
    if Journal(db).head() != 0:
        raise Error("replay requires an empty journal")
    var app = Scratchpad(db, recording=True)
    var panel = Panel()
    var packet = panel.frame(app.state())
    for i in range(len(recorded.events)):
        var action = panel.dispatch(recorded.events[i], packet.semantics)
        assert_equal(action, actions[i], String("unexpected action at event ", i))
        if action != IDLE:
            app.dispatch_visible(action, packet.semantics)
        packet = panel.frame(app.state())
        assert_equal(_row(action, app, packet), String(expected[i]) + "\n",
                     String("native replay diverged at event ", i))
        app.events = ""
    assert_equal(app.revision, 4)
    assert_equal(app.left.to_json(), "[1,2,3,4,5]")
    assert_true(not app.pending)
    print("PASS isolated replay of", len(recorded.events), "recorded AppKit inputs")
