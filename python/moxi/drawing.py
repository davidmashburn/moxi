"""Native canvas commands, in coordinates local to a component canvas node.

These values contain drawing intent only. The native Mojo host performs layout,
clipping and rendering; importing this module does not load a native runtime.
"""

from dataclasses import dataclass
from enum import IntEnum
from math import isfinite
from typing import NamedTuple, Tuple

from .component import Point, Rect


class Color(NamedTuple):
    red: float
    green: float
    blue: float
    alpha: float = 1.0


class CommandKind(IntEnum):
    RECT = 1
    ROUNDED_RECT = 2
    LINE = 3
    TEXT = 4


TRANSPARENT = Color(0, 0, 0, 0)
BLACK = Color(0, 0, 0)


@dataclass(frozen=True)
class Command:
    kind: CommandKind
    bounds: Rect = Rect(0, 0, 0, 0)
    fill: Color = TRANSPARENT
    stroke: Color = TRANSPARENT
    stroke_width: float = 0
    radius: float = 0
    start: Point = Point(0, 0)
    end: Point = Point(0, 0)
    text: str = ""
    font_size: float = 14


class Scene:
    """Ordered native rectangles, circles, lines and text.

    Every command is clipped to its canvas node. Build a fresh Scene whenever
    component state changes and return it with ``ColumnView.add_canvas``.
    """

    def __init__(self):
        self._commands = []

    @property
    def commands(self) -> Tuple[Command, ...]:
        return tuple(self._commands)

    def _append(self, command):
        if not isinstance(command.kind, CommandKind):
            raise ValueError("unknown native drawing command")
        values = (*command.bounds, *command.fill, *command.stroke,
                  command.stroke_width, command.radius, *command.start,
                  *command.end, command.font_size)
        if not all(isfinite(value) for value in values):
            raise ValueError("drawing coordinates and colors must be finite")
        if any(value < 0 or value > 1 for value in (*command.fill, *command.stroke)):
            raise ValueError("color channels must be between zero and one")
        if command.bounds.width < 0 or command.bounds.height < 0:
            raise ValueError("drawing sizes must be nonnegative")
        if command.stroke_width < 0 or command.radius < 0 or command.font_size <= 0:
            raise ValueError("invalid stroke width, corner radius or font size")
        self._commands.append(command)
        return self

    def rect(self, bounds: Rect, fill: Color, *, stroke=TRANSPARENT, stroke_width=0):
        return self._append(Command(CommandKind.RECT, bounds, fill, stroke, stroke_width))

    def rounded_rect(self, bounds: Rect, fill: Color, radius: float,
                     *, stroke=TRANSPARENT, stroke_width=0):
        return self._append(Command(CommandKind.ROUNDED_RECT, bounds, fill, stroke,
                                    stroke_width, radius))

    def circle(self, center: Point, radius: float, fill: Color,
               *, stroke=TRANSPARENT, stroke_width=0):
        return self.rounded_rect(Rect(center.x - radius, center.y - radius,
                                      radius * 2, radius * 2), fill, radius,
                                 stroke=stroke, stroke_width=stroke_width)

    def line(self, start: Point, end: Point, color: Color, width: float = 1):
        if width <= 0:
            raise ValueError("line width must be positive")
        return self._append(Command(CommandKind.LINE, stroke=color,
                                    stroke_width=width, start=start, end=end))

    def text(self, text: str, bounds: Rect, color: Color = BLACK, *, font_size=14):
        return self._append(Command(CommandKind.TEXT, bounds, color,
                                    text=str(text), font_size=font_size))
