"""Device-local pixel brush mechanics, independent of color and captured artwork."""
from moxi.host_preferences import LIMIT, preference_checksum
from moxi.pixel_brush import MAX_DIAMETER
from moxi.pixel_fade import BrushFade
from moxi.pixel_jitter import MAX_JITTER
from moxi_vector.airbrush import MAX_RATE
from moxi_vector.pixel_angle import NibSettings
from moxi_vector.pixel_symmetry import CONTINUOUS, MAX_SPACING, MAX_STEADY, SizePressure, OpacityPressure
from moxi_vector.wire import append_unsigned, read_unsigned, append_float64, read_float64


comptime VERSION = UInt8(1)
comptime PENCIL = UInt8(1)
comptime REVERSE = UInt8(2)
comptime PAYLOAD = 30
comptime BYTES = PAYLOAD+4


@fieldwise_init
struct Spray(ImplicitlyCopyable, Equatable):
    """Persist the behavior independently of the panel's action IDs."""
    var value: Int
    comptime OFF = Self(0)
    comptime TIMED = Self(1)
    comptime MOVING = Self(2)


@fieldwise_init
struct PixelPreset(ImplicitlyCopyable):
    var diameter: Int
    var pencil: Bool
    var hardness: Int
    var alpha: Int
    var spacing: Int
    var steady: Int
    var size: SizePressure
    var opacity: OpacityPressure
    var jitter: Int
    var shape: NibSettings
    var fade: BrushFade
    var spray: Spray
    var flow: Int
    var rate: Int

    def validate(self) raises:
        if (not 1 <= self.diameter <= MAX_DIAMETER or not 0 <= self.hardness <= 100
                or not 1 <= self.alpha <= 255 or not CONTINUOUS <= self.spacing <= MAX_SPACING
                or not 0 <= self.steady <= MAX_STEADY or not self.size.valid()
                or not self.opacity.valid() or not 0 <= self.jitter <= MAX_JITTER
                or not self.shape.valid() or not self.fade.valid()
                or not Spray.OFF.value <= self.spray.value <= Spray.MOVING.value
                or not 1 <= self.flow <= 100 or not 1 <= self.rate <= MAX_RATE):
            raise Error("Invalid pixel brush settings")

    def encode(self) raises -> List[UInt8]:
        comptime assert BYTES <= LIMIT
        self.validate()
        var data = List[UInt8](capacity=BYTES)
        data.append(VERSION)
        var flags = UInt8(0)
        if self.pencil:
            flags |= PENCIL
        if self.fade.reverse:
            flags |= REVERSE
        data.append(flags)
        append_unsigned(data,UInt64(self.diameter),2)
        data.append(UInt8(self.hardness))
        data.append(UInt8(self.alpha))
        data.append(UInt8(self.spacing))
        data.append(UInt8(self.steady))
        data.append(UInt8(self.size.midpoint))
        data.append(UInt8(self.size.minimum))
        data.append(UInt8(self.opacity.minimum))
        data.append(UInt8(self.jitter))
        data.append(UInt8(self.shape.mode))
        data.append(UInt8(self.shape.roundness))
        data.append(UInt8(self.shape.angle))
        data.append(UInt8(self.fade.target))
        append_unsigned(data,UInt64(self.fade.length),2)
        data.append(UInt8(self.fade.repeat))
        data.append(UInt8(self.spray.value))
        data.append(UInt8(self.flow))
        data.append(UInt8(self.rate))
        append_float64(data,self.size.speed)
        assert len(data) == PAYLOAD
        append_unsigned(data,UInt64(preference_checksum(data,PAYLOAD)),4)
        return data^

    @staticmethod
    def decode(data: List[UInt8]) raises -> Self:
        if len(data) != BYTES or data[0] != VERSION or data[1] & ~(PENCIL | REVERSE):
            raise Error("Unknown pixel brush")
        if read_unsigned(data,PAYLOAD,4) != UInt64(preference_checksum(data,PAYLOAD)):
            raise Error("Damaged pixel brush")
        var size = SizePressure(Int(data[8]),Int(data[9]),read_float64(data,22))
        var shape = NibSettings(Int(data[12]),Int(data[13]),Int(data[14]))
        var fade = BrushFade(Int(data[15]),Int(read_unsigned(data,16,2)),
                             Int(data[18]),Bool(data[1] & REVERSE))
        var brush = Self(Int(read_unsigned(data,2,2)),Bool(data[1] & PENCIL),
                         Int(data[4]),Int(data[5]),Int(data[6]),Int(data[7]),
                         size,OpacityPressure(Int(data[10])),Int(data[11]),shape,fade,
                         Spray(Int(data[19])),Int(data[20]),Int(data[21]))
        brush.validate()
        return brush
