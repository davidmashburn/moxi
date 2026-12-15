"""A reversible, hand-cranked spur gear train in a native Moxi component."""

from dataclasses import dataclass, field
from enum import Enum, IntEnum, auto
from functools import partial
from math import cos, hypot, pi, remainder, sin, sqrt, tau
from pathlib import Path

import moxi
from moxi.component import ColumnView, Component, EventKind, Node, NodeKind, Point, Rect
from moxi.drawing import Color, Scene
from moxi.radial import ClickableRadialControl


class Transmission(Enum):
    REDUCTION = (16, 24, 32, 16)
    DIRECT = (24, 24, 24, 16)
    OVERDRIVE = (32, 24, 16, 16)


class Control(IntEnum):
    TRAIN = auto()
    TOOLBAR = auto()
    SHIFT = auto()
    CRANK = auto()
    ZERO = auto()
    READOUT = auto()
    HISTORY_BAR = auto()
    UNDO = auto()
    REDO = auto()
    REDO_BRANCH = auto()


CASE = Color(0.075, 0.12, 0.14)
PLATE = Color(0.11, 0.17, 0.19)
RULE = Color(0.25, 0.32, 0.33)
PAPER = Color(0.91, 0.93, 0.88)
BRASS = Color(0.94, 0.68, 0.31)
STEEL = Color(0.57, 0.66, 0.66)
AQUA = Color(0.37, 0.82, 0.76)


class Shaft(IntEnum):
    INPUT = 0
    IDLER = 1
    OUTPUT = 2
    AUX = 3


CLUTCHES = (Shaft.OUTPUT, Shaft.AUX)
COLORS = (BRASS, STEEL, AQUA, Color(0.77, 0.68, 0.92))


def polar(center, radius, angle):
    return Point(center.x + radius * cos(angle), center.y + radius * sin(angle))


def geometry(width, height, teeth):
    # Fork the idler mesh at ±45°. Reserve room on the right for clutch labels.
    drive, idler, output, aux = teeth
    top = (idler + output) / sqrt(2)
    bottom = (idler + aux) / sqrt(2)
    centers = ((-idler-drive, 0), (0, 0), (top, -top), (bottom, bottom))
    left = -idler - 2 * drive
    right = max(top + output, bottom + aux)
    upper, lower = top + output, bottom + aux
    unit = max(0, min((width - 140) / (right - left + 4),
                      (height - 104) / (upper + lower + 4)))
    cx = (width - 110 - (right + left) * unit) / 2
    cy = (height + 76 + (upper - lower) * unit) / 2
    return [(Point(cx + x * unit, cy + y * unit), count * unit)
            for (x, y), count in zip(centers, teeth)], unit


def draw_wheel(scene, center, radius, teeth, phase, color, unit):
    # Diagrammatic spur teeth. Their width occupies half a pitch.
    scene.circle(center, radius - unit, color)
    for i in range(teeth):
        angle = phase + tau * i / teeth
        scene.line(polar(center, radius - 2 * unit, angle),
                   polar(center, radius + 0.85 * unit, angle), color, pi * unit)
    scene.circle(center, radius * 0.83, PLATE)
    scene.circle(center, radius * 0.73, PLATE, stroke=color, stroke_width=1)
    for i in range(6):
        angle = phase + tau * i / 6
        scene.line(polar(center, radius * 0.22, angle),
                   polar(center, radius * 0.69, angle), color, radius * 0.085)
    scene.circle(center, radius * 0.24, color)
    scene.circle(center, radius * 0.12, CASE)
    scene.circle(polar(center, radius * 0.78, phase), max(2, unit), PAPER)


@dataclass
class GearboxState:
    """The settings and mechanical positions saved by sessions and history."""

    transmission: Transmission = Transmission.REDUCTION
    angles: list[float] = field(default_factory=lambda: [0.0 for _ in Shaft])
    engaged: set[Shaft] = field(default_factory=lambda: set(CLUTCHES))

    def __post_init__(self):
        if len(self.angles) != len(Shaft):
            raise ValueError("Expected one angle per shaft")
        if not self.engaged.issubset(CLUTCHES):
            raise ValueError("Only output shafts have clutches")


class Gearbox(GearboxState, Component):
    def __init__(self):
        super().__init__()
        self.history = moxi.History(self, GearboxState, mode=moxi.HistoryMode.TREE)
        self.controls = {shaft: ClickableRadialControl(
            partial(self.drag_turn, shaft),
            partial(self.click_clutch, shaft) if shaft in CLUTCHES else None,
        ) for shaft in Shaft}
        self.captured = None
        self._drag_edit = False
        self._redo_branch = None

    @property
    def input_angle(self):
        return self.angles[Shaft.INPUT]

    def gain(self, shaft):
        teeth = self.transmission.value
        return (-1 if shaft == Shaft.IDLER else 1) * teeth[Shaft.INPUT] / teeth[shaft]

    def turn(self, shaft, delta):
        if shaft in CLUTCHES and shaft not in self.engaged:
            self.angles[shaft] += delta
        else:
            drive_delta = delta / self.gain(shaft)
            for driven in (Shaft.INPUT, Shaft.IDLER, *self.engaged):
                self.angles[driven] += drive_delta * self.gain(driven)
        return True

    def toggle(self, shaft):
        if shaft in self.engaged:
            self.engaged.remove(shaft)
        else:
            # Seat the nearest tooth in the idler gap, preserving whole turns.
            nominal = self.input_angle * self.gain(shaft)
            pitch = tau / self.transmission.value[shaft]
            self.angles[shaft] += remainder(nominal - self.angles[shaft], pitch)
            self.engaged.add(shaft)
        return True

    def drag_turn(self, shaft, delta):
        if not self._drag_edit:
            self.history.begin(f"Turn {shaft.name.lower()} gear")
            self._drag_edit = True
            self._redo_branch = None
        return self.turn(shaft, delta)

    def click_clutch(self, shaft):
        self._redo_branch = None
        with self.history.edit(f"Toggle {shaft.name.lower()} clutch"):
            return self.toggle(shaft)

    def wheel_scale(self, shaft):
        return 0.78 if shaft in CLUTCHES and shaft not in self.engaged else 1.0

    def build(self, bounds):
        view = ColumnView(bounds, padding=12, spacing=8)
        width = max(1, bounds.width - 24)
        height = max(320, bounds.height - 154)
        teeth = self.transmission.value
        wheels, unit = geometry(width, height, teeth)
        scene = Scene()
        scene.rounded_rect(Rect(0, 0, width, height), CASE, 10)
        scene.text("Gearbox", Rect(20, 10, 180, 38), PAPER, font_size=28)
        scene.text("Drag any gear to turn. Click either output gear to shift it in or out of mesh.", Rect(20, 49, width, 22), STEEL)
        scene.line(Point(20, 80), Point(max(21, width - 20), 80), RULE)
        for shaft in Shaft:
            if unit <= 0:
                break
            center, radius = wheels[shaft]
            scale = self.wheel_scale(shaft)
            color = COLORS[shaft]
            phase = self.angles[shaft] + (pi / teeth[shaft] if shaft == Shaft.IDLER else 0)
            if scale < 1:
                # The dark pocket and exposed seat read as a recessed clutch.
                scene.circle(center, radius, CASE, stroke=RULE, stroke_width=2)
            draw_wheel(scene, center, radius * scale, teeth[shaft], phase,
                       color if scale == 1 else STEEL, unit * scale)
            if shaft in CLUTCHES:
                x = center.x + radius + 10
                scene.text(f"{shaft.name}  /  {teeth[shaft]}T",
                           Rect(x, center.y - 18, 100, 20), color, font_size=12)
                scene.text("In mesh" if shaft in self.engaged else "Free",
                           Rect(x, center.y + 2, 100, 20), PAPER)
            else:
                if shaft == Shaft.IDLER:
                    label_x, label_y = center.x - 78, center.y - radius - 25
                else:
                    label_x, label_y = center.x - 35, center.y + radius + 8
                scene.text(f"{shaft.name}  /  {teeth[shaft]}T",
                           Rect(label_x, label_y, 88, 20),
                           color, font_size=12)
        view.add_canvas(Control.TRAIN, scene, height, label="Branched gear train with two output clutches")
        view.add(Node(Control.READOUT, NodeKind.LABEL,
                      f"{self.transmission.name.title()}   ·   {self.gain(Shaft.OUTPUT):g}× gearing"
                      f"     |     Input {self.input_angle/tau:+.3f} rev"
                      f"     Output {self.angles[Shaft.OUTPUT]/tau:+.3f}"
                      f"     Aux {self.angles[Shaft.AUX]/tau:+.3f}", height=28))
        view.add(Node(Control.TOOLBAR, NodeKind.ROW, height=34, spacing=8))
        for control, label in ((Control.SHIFT, "Shift ratio"), (Control.CRANK, "Crank ¼ turn"),
                               (Control.ZERO, "Zero shafts")):
            view.add(Node(control, NodeKind.BUTTON, label, parent=Control.TOOLBAR))

        view.add(Node(Control.HISTORY_BAR, NodeKind.ROW, height=34, spacing=8))
        for control, label, available in (
                (Control.UNDO, "Undo", self.history.can_undo),
                (Control.REDO, "Redo", self.history.can_redo)):
            kind = NodeKind.BUTTON if available else NodeKind.LABEL
            view.add(Node(control, kind, label if available else f"{label} unavailable",
                          parent=Control.HISTORY_BAR))
        branches = self.history.redo_branches
        if len(branches) > 1:
            branch = self._redo_branch
            if branch is None:
                label = f"Choose redo branch ({len(branches)})"
            else:
                label = f"Branch {branch + 1}/{len(branches)} · {branches[branch]}"
            view.add(Node(Control.REDO_BRANCH, NodeKind.BUTTON, label,
                          parent=Control.HISTORY_BAR,
                          accessibility_label=f"{label}. Select next redo branch"))
        return view

    def update(self, event, view):
        if event.kind in (EventKind.POINTER_CANCEL, EventKind.WINDOW_RESIZED):
            return self.cancel_capture()
        if event.is_activation and event.target in (
                Control.SHIFT, Control.CRANK, Control.ZERO,
                Control.UNDO, Control.REDO, Control.REDO_BRANCH):
            return self.activate(event.target)

        if event.kind != EventKind.POINTER_DOWN and self.captured is None:
            return False
        bounds = view.bounds_for(Control.TRAIN)
        point = Point(event.position.x - bounds.x, event.position.y - bounds.y)
        wheels, unit = geometry(bounds.width, bounds.height, self.transmission.value)
        finalized = False
        if event.kind == EventKind.POINTER_DOWN:
            finalized = self.cancel_capture()
            if event.target != Control.TRAIN or unit <= 0:
                return finalized
            for shaft in Shaft:
                center, radius = wheels[shaft]
                if hypot(point.x - center.x, point.y - center.y) <= (radius + unit) * self.wheel_scale(shaft):
                    self.captured = shaft
                    break
        if self.captured is None:
            return finalized
        shaft = self.captured
        center, radius = wheels[shaft]
        changed = self.controls[shaft].handle(event.kind, point, center,
                                              (radius + unit) * self.wheel_scale(shaft))
        if event.kind in (EventKind.DROP, EventKind.POINTER_UP, EventKind.CLICK):
            return self.cancel_capture() or changed
        return changed or finalized

    def activate(self, control):
        finalized = self.cancel_capture()
        if control == Control.REDO_BRANCH:
            branches = self.history.redo_branches
            if len(branches) < 2:
                return finalized
            branch = self._redo_branch
            self._redo_branch = 0 if branch is None else (branch + 1) % len(branches)
            return True
        if control in (Control.UNDO, Control.REDO):
            changed = (self.history.undo() if control == Control.UNDO
                       else self.history.redo(self._redo_branch))
            if changed:
                self._redo_branch = None
            return changed or finalized
        if control == Control.CRANK:
            self._redo_branch = None
            with self.history.edit("Crank ¼ turn"):
                return self.turn(Shaft.INPUT, pi / 2)
        if control == Control.ZERO and not any(self.angles):
            return finalized
        self._redo_branch = None
        with self.history.edit("Shift ratio" if control == Control.SHIFT else "Zero shafts"):
            if control == Control.SHIFT:
                modes = tuple(Transmission)
                self.transmission = modes[(modes.index(self.transmission) + 1) % len(modes)]
            self.angles = [0.0 for _ in Shaft]
        return True

    def cancel_capture(self):
        if self.captured is not None:
            self.controls[self.captured].cancel()
            self.captured = None
        if self._drag_edit:
            # A pointer cancellation ends the gesture and keeps the turns applied so far.
            self.history.commit()
            self._drag_edit = False
            return True
        return False


def create_component():
    return Gearbox()


if __name__ == "__main__":
    path = Path.home() / "Library/Application Support/Moxi/gearbox.json"
    moxi.run(create_component(), title="Moxi · Gearbox", width=820, height=550,
             session=moxi.SessionFile(path, GearboxState))
