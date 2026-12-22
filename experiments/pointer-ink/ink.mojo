"""One fixed-layout ink surface. Only frame-finalized strokes enter History."""

from std.collections import List
from moxi.column_view import ColumnView
from moxi.event import (
    DRAG_UPDATE_KIND,
    Event,
    POINTER_CANCEL_KIND,
    POINTER_DOWN_KIND,
    POINTER_MOVE_KIND,
    POINTER_UP_KIND,
)
from moxi.event_replay import event_replay_from_json
from moxi.geometry import Point
from moxi.history import History
from moxi.hosted_component import HostedPointerCapture
from moxi.scene import Scene
from moxi.style import Color
from moxi.view_node import CANVAS_KIND
from packets import Action, Contact, Device, Packet, Sample, Source, decode


def _enabled_canvas(view: ColumnView, target: Int) -> Bool:
    for i in range(view.child_count()):
        var node = view.child(i)
        if node.id == target:
            return node.kind == CANVAS_KIND and node.enabled
    return False


struct Stroke(Equatable, ImplicitlyCopyable):
    var id: Int
    var contact: Contact
    var source: Source
    var target: Int
    var points: List[Sample]

    def __init__(out self, id: Int, packet: Packet, target: Int):
        self.id = id
        self.contact = packet.contact
        self.source = packet.source
        self.target = target
        self.points = List[Sample]()

    def __init__(out self, *, copy: Self):
        self.id = copy.id
        self.contact = copy.contact
        self.source = copy.source
        self.target = copy.target
        self.points = copy.points.copy()

    def measure(mut self, packet: Packet) raises:
        # The batch replaces the scalar point. Validate it in full before
        # appending anything so a bad suffix never leaves a partial curve.
        var start = len(self.points)
        var micros = self.points[start - 1].micros if start else 0
        if not packet.samples:
            var p = packet.event.position
            self.points.append(Sample(start, micros, p.x, p.y, False, 0))
            return
        for i in range(len(packet.samples)):
            var s = packet.samples[i]
            if s.id != start + i or s.micros < micros:
                raise Error("Expected consecutive IDs and ordered measurements")
            micros = s.micros
        for s in packet.samples:
            self.points.append(s)

    def correct(mut self, packet: Packet) raises:
        for s in packet.samples:
            if s.id >= len(self.points):
                raise Error("Unknown sample ID")
        for s in packet.samples:
            self.points[s.id].has_pressure = True
            self.points[s.id].pressure = s.pressure

    def paint(self, view: ColumnView, mut scene: Scene):
        var color = Color(0.10, 0.31, 0.76, 1.0)
        if self.contact.owner.seat % 2:
            color = Color(0.78, 0.22, 0.09, 1.0)
        scene.push_clip(self.target, view.bounds_for(self.target))
        for i in range(len(self.points)):
            var a = self.points[max(0, i - 1)]
            var b = self.points[i]
            scene.append_line(self.id, Point(a.x, a.y), Point(b.x, b.y), color, b.width())
        scene.pop_clip()


struct Document(Equatable, ImplicitlyCopyable):
    var strokes: List[Stroke]

    def __init__(out self):
        self.strokes = List[Stroke]()

    def __init__(out self, *, copy: Self):
        self.strokes = copy.strokes.copy()


struct InkSurface:
    var document: Document
    var history: History[Document]
    var capture: HostedPointerCapture
    var active: List[Stroke]
    var released: List[Stroke]
    var latest: List[Contact]
    var retired: List[Device]
    var next_id: Int

    def __init__(out self) raises:
        self.document = Document()
        self.history = History[Document](limit=32)
        self.capture = HostedPointerCapture()
        self.active = List[Stroke]()
        self.released = List[Stroke]()
        self.latest = List[Contact]()
        self.retired = List[Device]()
        self.next_id = 1

    def finish_frame(mut self) raises:
        # Release order, against the current document. Never restore a
        # down-time snapshot on cancel, or record previews in the first place.
        for stroke in self.released:
            self.history.begin(self.document, String("Ink ", stroke.id))
            self.document.strokes.append(stroke)
            _ = self.history.commit(self.document)
        self.released.clear()

    def _cancel(mut self, index: Int):
        self.capture.forget(self.active[index].id)
        _ = self.active.pop(index)

    def _disconnect(mut self, owner: Device):
        self.retired.append(owner)
        var i = len(self.active)
        while i:
            i -= 1
            if self.active[i].contact.owner == owner:
                self._cancel(i)

    def _slot(self, contact: Contact) -> Int:
        for i in range(len(self.latest)):
            var old = self.latest[i]
            if old.owner == contact.owner and old.pointer == contact.pointer:
                return i
        return -1

    def _begin(mut self, view: ColumnView, packet: Packet) raises -> Int:
        var c = packet.contact
        if packet.source == Source.MERGED_MOUSE:
            for i in range(len(self.active)):
                if self.active[i].source == Source.MERGED_MOUSE:
                    # With no distinguishing token, accepting the next move
                    # or up could splice two physical gestures together.
                    if self.active[i].contact == c:
                        self._cancel(i)
                    return -1
        var slot = self._slot(c)
        if slot >= 0 and c.generation <= self.latest[slot].generation:
            return -1
        for stroke in self.active:
            if stroke.contact.owner == c.owner and stroke.contact.pointer == c.pointer:
                return -1
        var p = packet.event.position
        var target = view.hit_test(p)
        if target == -1 or not _enabled_canvas(view, target):
            return -1
        var stroke = Stroke(self.next_id, packet, target)
        stroke.measure(packet)
        if slot < 0:
            self.latest.append(c)
        else:
            self.latest[slot] = c
        # Hosted capture keys are plain integers. Allocate one per accepted
        # lifetime instead of packing unbounded host identifiers into bits.
        self.capture.begin(stroke.id, target, p)
        self.active.append(stroke^)
        self.next_id += 1
        return target

    def dispatch(mut self, view: ColumnView, packet: Packet) raises -> Int:
        """Return the actual routed target, or -1 for ignored/control traffic."""
        packet.validate()
        if packet.action == Action.FRAME_END:
            self.finish_frame()
            return -1
        var c = packet.contact
        if c.owner in self.retired:
            return -1
        if packet.action == Action.DISCONNECT:
            self._disconnect(c.owner)
            return -1
        if packet.action == Action.CORRECT:
            for i in range(len(self.released)):
                if self.released[i].contact == c and self.released[i].source == packet.source:
                    self.released[i].correct(packet)
                    return self.released[i].target
        var kind = packet.event.kind
        if kind == POINTER_DOWN_KIND:
            return self._begin(view, packet)
        for i in range(len(self.active)):
            if self.active[i].contact != c or self.active[i].source != packet.source:
                continue
            var id = self.active[i].id
            var target = self.capture.captured_target(id)
            if not _enabled_canvas(view, target):
                self._cancel(i)
                return -1
            if packet.action == Action.CORRECT:
                self.active[i].correct(packet)
            elif kind == POINTER_CANCEL_KIND:
                self._cancel(i)
            elif kind == POINTER_MOVE_KIND or kind == DRAG_UPDATE_KIND or kind == POINTER_UP_KIND:
                self.active[i].measure(packet)
                if kind == POINTER_UP_KIND:
                    self.capture.forget(id)
                    self.released.append(self.active.pop(i))
            else:
                return -1
            return target
        return -1

    def legacy(mut self, view: ColumnView, event: Event) raises -> Int:
        """In-order old archives lack generations, timestamps and pressure."""
        var owner = Device(0, 0, 0)
        var slot = self._slot(Contact(owner, event.pointer_id, 0))
        var generation = self.latest[slot].generation if slot >= 0 else 0
        if event.kind == POINTER_DOWN_KIND:
            # Old archives cannot disambiguate overlapping presses on one ID.
            # Drop the ambiguous gesture and wait for a fresh down.
            for i in range(len(self.active)):
                var old = self.active[i].contact
                if old.owner == owner and old.pointer == event.pointer_id:
                    self._cancel(i)
                    return -1
            generation += 1
        return self.dispatch(view, Packet(event, owner, generation, Source.MOUSE))

    def scene(self, view: ColumnView) -> Scene:
        var result = Scene()
        for stroke in self.document.strokes:
            stroke.paint(view, result)
        for stroke in self.released:
            stroke.paint(view, result)
        for stroke in self.active:
            stroke.paint(view, result)
        return result^


def replay(view: ColumnView, wire: String, *, legacy: Bool = False) raises -> InkSurface:
    """Replay one bounded recording on a fresh surface. EOF closes the last frame."""
    var ink = InkSurface()
    if legacy:
        var archive = event_replay_from_json(wire)
        for event in archive.events:
            _ = ink.legacy(view, event)
    else:
        for packet in decode(wire):
            _ = ink.dispatch(view, packet)
    ink.finish_frame()
    return ink^
