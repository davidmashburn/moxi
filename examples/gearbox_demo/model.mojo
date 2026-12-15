"""Value-owned gearbox state, with the Python demo's portable session shape."""

from std.collections import List, Set
from std.math import isfinite, round
from moxi.session_file import SessionState, SessionValue, session_encode, session_decode

comptime PI = Float64(3.14159265358979323846)
comptime TAU = 2 * PI
comptime NO_SHAFT = -1


struct Shaft(Equatable, Hashable, ImplicitlyCopyable, SessionValue, Defaultable):
    var value: Int
    comptime INPUT = Self(0)
    comptime IDLER = Self(1)
    comptime OUTPUT = Self(2)
    comptime AUX = Self(3)

    def __init__(out self):
        self.value = 0

    def __init__(out self, value: Int):
        self.value = value

    def name(self) -> String:
        if self == Self.INPUT: return "INPUT"
        if self == Self.IDLER: return "IDLER"
        if self == Self.OUTPUT: return "OUTPUT"
        return "AUX"

    def to_session_json(self) raises -> String:
        if self.value < Self.INPUT.value or self.value > Self.AUX.value:
            raise Error("Unknown gearbox shaft")
        return session_encode(self.name())

    @staticmethod
    def from_session_json(source: String) raises -> Self:
        var name = session_decode[String](source)
        for i in range(4):
            if Self(i).name() == name: return Self(i)
        raise Error("Unknown gearbox shaft")


struct Transmission(Equatable, ImplicitlyCopyable, SessionValue, Defaultable):
    var value: Int
    comptime REDUCTION = Self(0)
    comptime DIRECT = Self(1)
    comptime OVERDRIVE = Self(2)

    def __init__(out self):
        self.value = 0

    def __init__(out self, value: Int):
        self.value = value

    def name(self) -> String:
        if self == Self.REDUCTION: return "REDUCTION"
        if self == Self.DIRECT: return "DIRECT"
        return "OVERDRIVE"

    @staticmethod
    def parse(name: String) raises -> Self:
        if name == "REDUCTION": return Self.REDUCTION
        if name == "DIRECT": return Self.DIRECT
        if name == "OVERDRIVE": return Self.OVERDRIVE
        raise Error("Unknown gearbox transmission")

    def to_session_json(self) raises -> String:
        if self != Self.REDUCTION and self != Self.DIRECT and self != Self.OVERDRIVE:
            raise Error("Unknown gearbox transmission")
        return session_encode(self.name())

    @staticmethod
    def from_session_json(source: String) raises -> Self:
        return Self.parse(session_decode[String](source))

    def teeth(self, shaft: Shaft) -> Int:
        if shaft == Shaft.AUX: return 16
        if shaft == Shaft.IDLER: return 24
        if self == Self.REDUCTION:
            return 16 if shaft == Shaft.INPUT else 32
        if self == Self.DIRECT: return 24
        return 32 if shaft == Shaft.INPUT else 16


struct GearboxState(ImplicitlyCopyable, Equatable, SessionState):
    """History and persistence contain settings and angles, never pointer capture."""

    var transmission: Transmission
    var angles: List[Float64]
    var engaged: Set[Shaft]

    def __init__(out self):
        self.transmission = Transmission.REDUCTION
        self.angles = [Float64(0), Float64(0), Float64(0), Float64(0)]
        self.engaged = Set[Shaft]()
        self.engaged.add(Shaft.OUTPUT)
        self.engaged.add(Shaft.AUX)

    def __init__(out self, *, copy: Self):
        self.transmission = copy.transmission
        self.angles = copy.angles.copy()
        self.engaged = copy.engaged.copy()

    def validate(self) raises:
        if self.transmission != Transmission.REDUCTION and self.transmission != Transmission.DIRECT and self.transmission != Transmission.OVERDRIVE:
            raise Error("Unknown gearbox transmission")
        if len(self.angles) != 4:
            raise Error("Expected one angle per shaft")
        for angle in self.angles:
            if not isfinite(angle):
                raise Error("Shaft angles must be finite")
        for shaft in self.engaged:
            if shaft != Shaft.OUTPUT and shaft != Shaft.AUX:
                raise Error("Only unique output shafts have clutches")

    def angle(self, shaft: Shaft) -> Float64:
        return self.angles[shaft.value]

    def is_engaged(self, shaft: Shaft) -> Bool:
        if shaft == Shaft.INPUT or shaft == Shaft.IDLER: return True
        return shaft in self.engaged

    def gain(self, shaft: Shaft) -> Float64:
        var ratio = Float64(self.transmission.teeth(Shaft.INPUT)) / Float64(self.transmission.teeth(shaft))
        return -ratio if shaft == Shaft.IDLER else ratio

    def turn(mut self, shaft: Shaft, delta: Float64):
        if not self.is_engaged(shaft):
            self.angles[shaft.value] += delta
        else:
            var drive = delta / self.gain(shaft)
            self.angles[Shaft.INPUT.value] += drive
            self.angles[Shaft.IDLER.value] += drive * self.gain(Shaft.IDLER)
            for driven in self.engaged:
                self.angles[driven.value] += drive * self.gain(driven)

    def toggle(mut self, shaft: Shaft) -> Bool:
        if shaft != Shaft.OUTPUT and shaft != Shaft.AUX: return False
        if self.is_engaged(shaft):
            var remaining = Set[Shaft]()
            for member in self.engaged:
                if member != shaft: remaining.add(member)
            self.engaged = remaining^
        else:
            # Seat the nearest tooth while preserving complete independent turns.
            var pitch = TAU / Float64(self.transmission.teeth(shaft))
            var difference = self.angle(Shaft.INPUT) * self.gain(shaft) - self.angle(shaft)
            var correction = difference - round(difference / pitch) * pitch
            self.angles[shaft.value] += correction
            self.engaged.add(shaft)
        return True

    def zero(mut self):
        for i in range(4): self.angles[i] = 0

    def shift(mut self):
        if self.transmission == Transmission.REDUCTION: self.transmission = Transmission.DIRECT
        elif self.transmission == Transmission.DIRECT: self.transmission = Transmission.OVERDRIVE
        else: self.transmission = Transmission.REDUCTION
        self.zero()
