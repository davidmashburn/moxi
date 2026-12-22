"""Opt-in replay envelope. The nested Event is an unmodified Moxi row."""

from std.collections import List
from std.math import isfinite
from moxi.event import Event, NONE_KIND, POINTER_CANCEL_KIND
from moxi.event_replay import (
    EVENT_REPLAY_MAX_CODEPOINTS,
    EVENT_REPLAY_MAX_EVENTS,
    _ReplayReader,
    _float_bits,
    _float_from_bits,
    event_to_json,
)

comptime FORMAT = 1
comptime MAX_BATCH = 64


@fieldwise_init
struct Source(Equatable, ImplicitlyCopyable):
    var value: Int
    comptime PEN = Self(1)
    comptime MOUSE = Self(2)
    comptime MERGED_MOUSE = Self(3)


@fieldwise_init
struct Action(Equatable, ImplicitlyCopyable):
    var value: Int
    comptime INPUT = Self(0)
    comptime CORRECT = Self(1)
    comptime DISCONNECT = Self(2)
    comptime FRAME_END = Self(3)


@fieldwise_init
struct Device(Equatable, ImplicitlyCopyable):
    var seat: Int
    var device: Int
    var epoch: Int


@fieldwise_init
struct Contact(Equatable, ImplicitlyCopyable):
    var owner: Device
    var pointer: Int
    var generation: Int


@fieldwise_init
struct Sample(Equatable, ImplicitlyCopyable):
    """Ordered measured content points. Correction rows use only id and pressure."""

    var id: Int
    var micros: Int
    var x: Float32
    var y: Float32
    var has_pressure: Bool
    var pressure: Float32

    def width(self) -> Float32:
        return 1.0 + 8.0 * self.pressure if self.has_pressure else 3.0


struct Packet:
    var action: Action
    var source: Source
    var contact: Contact
    var event: Event
    var samples: List[Sample]

    def __init__(
        out self,
        event: Event,
        owner: Device,
        generation: Int,
        source: Source = Source.PEN,
        action: Action = Action.INPUT,
    ):
        self.event = event
        self.action = action
        self.source = source
        # A merged host exposes one logical mouse. Never infer seats from
        # changing coordinates, button masks or fabricated physical IDs.
        if source == Source.MERGED_MOUSE:
            self.event.pointer_id = 0
            self.contact = Contact(Device(0, 0, owner.epoch), 0, generation)
        else:
            self.contact = Contact(owner, event.pointer_id, generation)
        self.samples = List[Sample]()

    def validate(self) raises:
        var d = self.contact.owner
        if d.seat < 0 or d.device < 0 or d.epoch < 0 or self.contact.generation < 0:
            raise Error("Invalid contact identity")
        if self.source == Source.MERGED_MOUSE and (d.seat or d.device or self.contact.pointer):
            raise Error("Merged mouse must use the default logical pointer")
        if self.event.pointer_id != self.contact.pointer:
            raise Error("Mismatched pointer")
        if (
            self.source != Source.PEN
            and self.source != Source.MOUSE
            and self.source != Source.MERGED_MOUSE
        ):
            raise Error("Unsupported source")
        if self.action == Action.CORRECT:
            if self.event.kind != NONE_KIND or not self.samples:
                raise Error("Expected pressure corrections")
        elif self.action == Action.DISCONNECT or self.action == Action.FRAME_END:
            if self.event.kind != NONE_KIND or self.samples:
                raise Error("Unexpected control payload")
        elif self.action != Action.INPUT:
            raise Error("Unsupported packet")
        elif not isfinite(self.event.position.x) or not isfinite(self.event.position.y):
            raise Error("Invalid scalar position")
        elif self.event.kind == POINTER_CANCEL_KIND and self.samples:
            raise Error("Unexpected cancel samples")
        if len(self.samples) > MAX_BATCH:
            raise Error("Oversized sample batch")
        for s in self.samples:
            if s.id < 0 or s.micros < 0 or not isfinite(s.x) or not isfinite(s.y):
                raise Error("Invalid point")
            if not isfinite(s.pressure) or s.pressure < 0 or s.pressure > 1:
                raise Error("Pressure outside unit interval")
            if self.action == Action.CORRECT and not s.has_pressure:
                raise Error("Missing corrected pressure")

    def to_json(self) raises -> String:
        self.validate()
        var d = self.contact.owner
        var out_json = String(
            "[",
            self.action.value,
            ",",
            self.source.value,
            ",",
            d.seat,
            ",",
            d.device,
            ",",
            d.epoch,
            ",",
            self.contact.generation,
            ",",
            event_to_json(self.event),
            ",[",
        )
        for i in range(len(self.samples)):
            var s = self.samples[i]
            if i:
                out_json += ","
            out_json += String(
                "[",
                s.id,
                ",",
                s.micros,
                ",",
                _float_bits(s.x),
                ",",
                _float_bits(s.y),
                ",",
                Int(s.has_pressure),
                ",",
                _float_bits(s.pressure),
                "]",
            )
        return out_json + "]]"


def encode(packets: List[Packet]) raises -> String:
    if len(packets) > EVENT_REPLAY_MAX_EVENTS:
        raise Error("Too many packets")
    var result = String("[", FORMAT, ",[")
    for i in range(len(packets)):
        if i:
            result += ","
        result += packets[i].to_json()
        if result.count_codepoints() + 2 > EVENT_REPLAY_MAX_CODEPOINTS:
            raise Error("Pointer recording exceeds the fixture size limit")
    return result + "]]"


def decode(wire: String) raises -> List[Packet]:
    var reader = _ReplayReader(wire)
    reader.expect("[")
    if reader.integer() != FORMAT:
        raise Error("Unsupported pointer envelope")
    reader.expect(",")
    reader.expect("[")
    var packets = List[Packet]()
    while reader.peek() != "]":
        if len(packets) >= EVENT_REPLAY_MAX_EVENTS:
            raise Error("Too many packets")
        if packets:
            reader.expect(",")
        reader.expect("[")
        var action = Action(reader.integer())
        var source = Source(reader.next_integer())
        var seat = reader.next_integer()
        var device = reader.next_integer()
        var owner = Device(seat, device, reader.next_integer())
        var generation = reader.next_integer()
        reader.expect(",")
        var event = reader.event()
        var packet = Packet(event, owner, generation, source, action)
        if packet.contact.owner != owner or packet.event.pointer_id != event.pointer_id:
            raise Error("Noncanonical merged mouse identity")
        reader.expect(",")
        reader.expect("[")
        while reader.peek() != "]":
            if len(packet.samples) >= MAX_BATCH:
                raise Error("Oversized sample batch")
            if packet.samples:
                reader.expect(",")
            reader.expect("[")
            var id = reader.integer()
            var micros = reader.next_integer()
            var x = _float_from_bits(reader.next_integer())
            var y = _float_from_bits(reader.next_integer())
            var present = reader.next_integer()
            if present != 0 and present != 1:
                raise Error("Invalid pressure flag")
            var pressure = _float_from_bits(reader.next_integer())
            reader.expect("]")
            packet.samples.append(Sample(id, micros, x, y, present == 1, pressure))
        reader.expect("]")
        reader.expect("]")
        packet.validate()
        packets.append(packet^)
    reader.expect("]")
    reader.expect("]")
    reader.finish()
    return packets^
