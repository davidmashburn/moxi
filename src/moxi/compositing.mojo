"""Blend a finished transparency group with the artwork behind it."""

struct BlendMode(ImplicitlyCopyable, Equatable):
    var value: Int

    def __init__(out self, value: Int):
        self.value = value

    # Stable archive and host values.
    comptime NORMAL = Self(0)
    comptime MULTIPLY = Self(1)
    comptime SCREEN = Self(2)
    comptime OVERLAY = Self(3)
    comptime DARKEN = Self(4)
    comptime LIGHTEN = Self(5)
    comptime COLOR_DODGE = Self(6)
    comptime COLOR_BURN = Self(7)
    comptime SOFT_LIGHT = Self(8)
    comptime HARD_LIGHT = Self(9)
    comptime DIFFERENCE = Self(10)
    comptime EXCLUSION = Self(11)
    comptime HUE = Self(12)
    comptime SATURATION = Self(13)
    comptime COLOR = Self(14)
    comptime LUMINOSITY = Self(15)
    comptime COUNT = 16

    def valid(self) -> Bool:
        return 0 <= self.value < Self.COUNT

    def css(self) -> String:
        if self == Self.NORMAL:
            return "normal"
        if self == Self.MULTIPLY:
            return "multiply"
        if self == Self.SCREEN:
            return "screen"
        if self == Self.OVERLAY:
            return "overlay"
        if self == Self.DARKEN:
            return "darken"
        if self == Self.LIGHTEN:
            return "lighten"
        if self == Self.COLOR_DODGE:
            return "color-dodge"
        if self == Self.COLOR_BURN:
            return "color-burn"
        if self == Self.SOFT_LIGHT:
            return "soft-light"
        if self == Self.HARD_LIGHT:
            return "hard-light"
        if self == Self.DIFFERENCE:
            return "difference"
        if self == Self.EXCLUSION:
            return "exclusion"
        if self == Self.HUE:
            return "hue"
        if self == Self.SATURATION:
            return "saturation"
        if self == Self.COLOR:
            return "color"
        if self == Self.LUMINOSITY:
            return "luminosity"
        return ""

    @staticmethod
    def parse(value: String) raises -> Self:
        for i in range(Self.COUNT):
            if Self(i).css() == value:
                return Self(i)
        raise Error("Unsupported blend mode")
