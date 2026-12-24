"""Portable input and frame production used by the native executable and tests."""

from std.math import atan2, sqrt, round
from moxi.geometry import Point, Rect, Size
from moxi.event import *
from moxi.auto_history import AutomaticHistory, dispatch_with_history, history_command
from moxi.history import HISTORY_REDO_ACTION, HISTORY_UNDO_ACTION, HistoryMode
from moxi.frame import FramePacket, SurfaceMetrics
from moxi.invalidation import INVALIDATE_ALL
from moxi.paint import PaintCommand
from moxi.style import Style
from moxi.view_node import LABEL_KIND, BUTTON_KIND, CANVAS_KIND
from moxi.accessibility import Semantics, ROLE_CONTAINER, ROLE_BUTTON, ROLE_SLIDER, ACTION_PRESS, ACTION_INCREMENT, ACTION_DECREMENT
from .model import GearboxState, Shaft, NO_SHAFT, PI, TAU
from .drawing import GearLayout, draw_train, turns, CASE, PLATE, PAPER, STEEL, AQUA, RULE

comptime ROOT_ID = 1
comptime TRAIN_ID = 2
comptime READOUT_ID = 3
comptime SHIFT_ID = 10
comptime CRANK_ID = 11
comptime ZERO_ID = 12
comptime UNDO_ID = 13
comptime REDO_ID = 14
comptime REDO_BRANCH_ID = 15
comptime STATUS_ID = 16
comptime SHAFT_ID_BASE = 100
comptime NO_CONTROL = -1
comptime NO_BRANCH = -1


def distance(a: Point, b: Point) -> Float32:
    var dx = a.x - b.x
    var dy = a.y - b.y
    return sqrt(dx * dx + dy * dy)


struct Gearbox:
    var state: GearboxState
    var history: AutomaticHistory[GearboxState]
    var captured: Int
    var origin: Point
    var last_angle: Float64
    var has_angle: Bool
    var dragging: Bool
    var pressed: Int
    var focused: Int
    var redo_branch: Int
    var size: Size
    var session_status: String

    def __init__(out self) raises:
        self.state = GearboxState()
        self.history = AutomaticHistory[GearboxState](mode=HistoryMode.TREE)
        self.captured = NO_SHAFT
        self.origin = Point(0, 0)
        self.last_angle = 0
        self.has_angle = False
        self.dragging = False
        self.pressed = NO_CONTROL
        self.focused = CRANK_ID
        self.redo_branch = NO_BRANCH
        self.size = Size(860, 590)
        self.session_status = "New session"

    def train_bounds(self) -> Rect:
        return Rect(12, 12, max(Float32(1), self.size.width - 24), max(Float32(320), self.size.height - 188))

    def control_bounds(self, id: Int) -> Rect:
        var train = self.train_bounds()
        var y = train.y + train.height + 40
        var width = (self.size.width - 40) / 3
        if id >= SHIFT_ID and id <= ZERO_ID:
            return Rect(12 + Float32(id-SHIFT_ID) * (width+8), y, width, 34)
        if id == UNDO_ID: return Rect(12, y + 42, 120, 34)
        if id == REDO_ID: return Rect(140, y + 42, 120, 34)
        if id == REDO_BRANCH_ID: return Rect(268, y + 42, self.size.width - 280, 34)
        return Rect(0, 0, 0, 0)

    def hit_control(self, point: Point) -> Int:
        for id in range(SHIFT_ID, REDO_BRANCH_ID + 1):
            if self.control_bounds(id).contains(point): return id
        return NO_CONTROL

    def wheel_scale(self, shaft: Shaft) -> Float32:
        return 1 if self.state.is_engaged(shaft) else Float32(0.78)

    def _release_capture(mut self):
        self.captured = NO_SHAFT
        self.has_angle = False
        self.dragging = False
        self.pressed = NO_CONTROL

    def finish_capture(mut self) -> Bool:
        """Retire capture and retain any turns already made."""
        self._release_capture()
        return self.history.finish_gesture(self.state)

    def activate(mut self, id: Int) raises -> Bool:
        return self.dispatch(Event(SemanticActionEvent(id, ACTION_PRESS)))

    def _activate(mut self, id: Int) -> Bool:
        self._release_capture()
        if id == REDO_BRANCH_ID:
            var branches = self.history.redo_branches(self.state)
            if len(branches) < 2: return False
            self.redo_branch = 0 if self.redo_branch == NO_BRANCH else (self.redo_branch + 1) % len(branches)
            return True
        if id == CRANK_ID:
            self.state.turn(Shaft.INPUT, PI / 2)
        elif id == SHIFT_ID:
            self.state.shift()
        elif id == ZERO_ID:
            self.state.zero()
        elif id == SHAFT_ID_BASE + Shaft.OUTPUT.value or id == SHAFT_ID_BASE + Shaft.AUX.value:
            _ = self.state.toggle(Shaft(id - SHAFT_ID_BASE))
        else:
            return False
        self.redo_branch = NO_BRANCH
        return True

    def _activated_control(self, event: Event) -> Int:
        if event.kind == ACTION_KIND:
            return event.target
        if event.kind == KEY_DOWN_KIND and (event.key == KEY_ENTER or event.key == KEY_SPACE):
            return self.focused
        if (
            self.pressed != NO_CONTROL
            and (event.kind == POINTER_UP_KIND or event.kind == CLICK_KIND)
            and self.hit_control(event.position) == self.pressed
        ):
            return self.pressed
        return NO_CONTROL

    def _history_label(self, event: Event, control: Int) -> String:
        if control == CRANK_ID: return "Crank quarter turn"
        if control == SHIFT_ID: return "Shift ratio"
        if control == ZERO_ID: return "Zero shafts"
        if control >= SHAFT_ID_BASE and control < SHAFT_ID_BASE + 4:
            var shaft = Shaft(control - SHAFT_ID_BASE)
            if event.kind == ACTION_KIND and (event.action_id == ACTION_INCREMENT or event.action_id == ACTION_DECREMENT):
                return String("Turn ", shaft.name())
            return String("Toggle ", shaft.name(), " clutch")
        if self.captured != NO_SHAFT:
            var shaft = Shaft(self.captured)
            if (
                (event.kind == POINTER_UP_KIND or event.kind == CLICK_KIND)
                and not self.dragging
                and distance(event.position, self.origin) < 4
                and (shaft == Shaft.OUTPUT or shaft == Shaft.AUX)
            ):
                return String("Toggle ", shaft.name(), " clutch")
            return String("Turn ", shaft.name(), " gear")
        return ""

    def focus_next(mut self, backward: Bool):
        var controls = [SHIFT_ID, CRANK_ID, ZERO_ID, UNDO_ID, REDO_ID, REDO_BRANCH_ID, SHAFT_ID_BASE + Shaft.OUTPUT.value, SHAFT_ID_BASE + Shaft.AUX.value]
        var index = 0
        for i in range(len(controls)):
            if controls[i] == self.focused: index = i
        for _ in range(len(controls)):
            index = (index + len(controls) + (-1 if backward else 1)) % len(controls)
            var id = controls[index]
            if id == UNDO_ID and not self.history.can_undo(self.state): continue
            if id == REDO_ID and not self.history.can_redo(self.state): continue
            if id == REDO_BRANCH_ID and len(self.history.redo_branches(self.state)) < 2: continue
            self.focused = id
            return

    def dispatch(mut self, event: Event) raises -> Bool:
        var control = self._activated_control(event)
        var routed = event
        if control == UNDO_ID or control == REDO_ID:
            routed = Event(ActionEvent(HISTORY_UNDO_ACTION if control == UNDO_ID else HISTORY_REDO_ACTION))
        var command = history_command(routed)
        # Ignored discrete input would end the history group while the
        # wheel keeps taking drag updates. Keep the whole turn together.
        if self.captured != NO_SHAFT and command == NO_ACTION:
            if event.kind == SCROLL_KIND or event.kind == TEXT_INPUT_KIND:
                return False
            if (
                event.kind == KEY_DOWN_KIND
                and event.key != KEY_TAB and event.key != KEY_ESCAPE
                and event.key != KEY_ENTER and event.key != KEY_SPACE
            ):
                return False
        var had_capture = False
        if command != NO_ACTION:
            had_capture = self.captured != NO_SHAFT or self.pressed != NO_CONTROL
            self._release_capture()
        var label = self._history_label(event, control)
        var branch = self.redo_branch
        var changed = dispatch_with_history[Self, GearboxState, "state"](
            self,
            routed,
            Self._update,
            label=label,
            redo_branch=branch,
        )
        if changed and command != NO_ACTION:
            self.redo_branch = NO_BRANCH
        return changed or had_capture

    def _update(mut self, event: Event) -> Bool:
        if event.kind == WINDOW_RESIZED_KIND:
            self._release_capture()
            self.size = event.size
            return True
        if event.kind == POINTER_CANCEL_KIND:
            var active = self.captured != NO_SHAFT or self.pressed != NO_CONTROL
            self._release_capture()
            return active
        if event.kind == FOCUS_KIND:
            self.focused = event.target
            return True
        if event.kind == ACTION_KIND:
            if event.target >= SHAFT_ID_BASE and event.target < SHAFT_ID_BASE + 4:
                var shaft = Shaft(event.target - SHAFT_ID_BASE)
                if event.action_id == ACTION_INCREMENT or event.action_id == ACTION_DECREMENT:
                    self._release_capture()
                    var delta = PI / 12 if event.action_id == ACTION_INCREMENT else -PI / 12
                    self.state.turn(shaft, delta)
                    self.redo_branch = NO_BRANCH
                    return True
            return self._activate(event.target)
        if event.kind == KEY_DOWN_KIND:
            if event.key == KEY_TAB:
                self.focus_next((event.modifiers & MOD_SHIFT) != 0)
                return True
            if event.key == KEY_ESCAPE:
                var active = self.captured != NO_SHAFT or self.pressed != NO_CONTROL
                self._release_capture()
                return active
            if event.key == KEY_ENTER or event.key == KEY_SPACE:
                return self._activate(self.focused)
            return False
        if event.kind == POINTER_DOWN_KIND:
            self._release_capture()
            self.pressed = self.hit_control(event.position)
            if self.pressed != NO_CONTROL:
                self.focused = self.pressed
                return True
            if not self.train_bounds().contains(event.position): return False
            var layout = GearLayout(self.train_bounds(), self.state.transmission)
            for i in range(4):
                var shaft = Shaft(i)
                var wheel = layout.wheels[i]
                var radius = (wheel.radius + layout.unit) * self.wheel_scale(shaft)
                var d = distance(event.position, wheel.center)
                if radius > 0 and d <= radius:
                    self.captured = i
                    self.focused = SHAFT_ID_BASE + i
                    self.origin = event.position
                    self.has_angle = d > radius * 0.12
                    if self.has_angle:
                        self.last_angle = atan2(Float64(event.position.y - wheel.center.y), Float64(event.position.x - wheel.center.x))
                    return True
            return False
        if self.pressed != NO_CONTROL:
            if event.kind == POINTER_UP_KIND or event.kind == CLICK_KIND:
                var id = self.pressed
                self.pressed = NO_CONTROL
                if self.hit_control(event.position) == id: _ = self._activate(id)
                return True
            return False
        if self.captured == NO_SHAFT: return False
        var finish = event.kind == POINTER_UP_KIND or event.kind == DROP_KIND or event.kind == CLICK_KIND
        if not finish and event.kind != DRAG_BEGIN_KIND and event.kind != DRAG_UPDATE_KIND and event.kind != POINTER_MOVE_KIND:
            return False
        var shaft = Shaft(self.captured)
        var layout = GearLayout(self.train_bounds(), self.state.transmission)
        var wheel = layout.wheels[self.captured]
        var radius = (wheel.radius + layout.unit) * self.wheel_scale(shaft)
        var d = distance(event.position, wheel.center)
        var angular = d > radius * 0.12
        var angle = Float64(0)
        if angular:
            angle = atan2(Float64(event.position.y - wheel.center.y), Float64(event.position.x - wheel.center.x))
        if event.kind == DRAG_BEGIN_KIND or event.kind == DRAG_UPDATE_KIND or event.kind == DROP_KIND or distance(event.position, self.origin) >= 4:
            self.dragging = True
        var changed = False
        if self.dragging:
            if angular and self.has_angle:
                var delta = angle - self.last_angle
                delta -= round(delta / TAU) * TAU
                if delta != 0:
                    self.state.turn(shaft, delta)
                    self.redo_branch = NO_BRANCH
                    changed = True
            self.has_angle = angular
            self.last_angle = angle
        elif finish and d <= radius and (shaft == Shaft.OUTPUT or shaft == Shaft.AUX):
            changed = self._activate(SHAFT_ID_BASE + shaft.value)
        if finish:
            self._release_capture()
            return True
        return changed

    def _command(self, mut frame: FramePacket, kind: Int, id: Int, label: String, bounds: Rect, enabled: Bool = True) raises:
        var style = Style(PLATE, PAPER if enabled else STEEL, 6, 14)
        if kind == LABEL_KIND: style.fill = CASE
        if kind == BUTTON_KIND:
            style.border = RULE
            style.border_width = 1
            if self.focused == id:
                style.border = AQUA
                style.border_width = 2
        var command = PaintCommand(kind, id, len(frame.commands), label, bounds, style)
        command.enabled = enabled
        command.focused = self.focused == id
        command.pressed = self.pressed == id
        command.semantics.parent_id = ROOT_ID
        command.semantics.enabled = enabled
        command.semantics.focused = command.focused
        frame.semantics.append(command.semantics)
        frame.commands.append(command)

    def frame(mut self, size: Size) raises -> FramePacket:
        self.size = size
        var packet = FramePacket(SurfaceMetrics(size))
        packet.invalidation.invalidate(INVALIDATE_ALL, Rect(0, 0, size.width, size.height))
        var root = Semantics(ROOT_ID, ROLE_CONTAINER, "Mojo gearbox")
        root.bounds = Rect(0, 0, size.width, size.height)
        packet.semantics.append(root)
        self._command(packet, CANVAS_KIND, TRAIN_ID, "Branched gear train with two output clutches", self.train_bounds())
        packet.custom_layer = TRAIN_ID
        packet.scene = draw_train(self.state, self.train_bounds())
        packet.scene_clip = self.train_bounds()
        var y = self.train_bounds().y + self.train_bounds().height
        self._command(packet, LABEL_KIND, READOUT_ID, String(self.state.transmission.name(), " · ", self.state.gain(Shaft.OUTPUT), "x    |    Input ", turns(self.state.angle(Shaft.INPUT)), " rev    Output ", turns(self.state.angle(Shaft.OUTPUT)), "    Aux ", turns(self.state.angle(Shaft.AUX))), Rect(12, y + 8, size.width - 24, 24))
        self._command(packet, BUTTON_KIND, SHIFT_ID, "Shift ratio", self.control_bounds(SHIFT_ID))
        self._command(packet, BUTTON_KIND, CRANK_ID, "Crank ¼ turn", self.control_bounds(CRANK_ID))
        self._command(packet, BUTTON_KIND, ZERO_ID, "Zero shafts", self.control_bounds(ZERO_ID))
        self._command(packet, BUTTON_KIND, UNDO_ID, "Undo", self.control_bounds(UNDO_ID), self.history.can_undo(self.state))
        self._command(packet, BUTTON_KIND, REDO_ID, "Redo", self.control_bounds(REDO_ID), self.history.can_redo(self.state))
        var branches = self.history.redo_branches(self.state)
        if len(branches) > 1:
            var label = String("Choose redo branch (", len(branches), ")")
            if self.redo_branch >= 0 and self.redo_branch < len(branches):
                label = String("Branch ", self.redo_branch + 1, "/", len(branches), " · ", branches[self.redo_branch])
            self._command(packet, BUTTON_KIND, REDO_BRANCH_ID, label, self.control_bounds(REDO_BRANCH_ID))
        self._command(packet, LABEL_KIND, STATUS_ID, self.session_status, Rect(12, y + 124, size.width - 24, 24))
        var layout = GearLayout(self.train_bounds(), self.state.transmission)
        for i in range(4):
            var shaft = Shaft(i)
            var wheel = layout.wheels[i]
            var radius = (wheel.radius + layout.unit) * self.wheel_scale(shaft)
            var clutch = shaft == Shaft.OUTPUT or shaft == Shaft.AUX
            var item = Semantics(SHAFT_ID_BASE + i, ROLE_BUTTON if clutch else ROLE_SLIDER, String(shaft.name(), " gear", " clutch" if clutch else ""))
            item.parent_id = TRAIN_ID
            item.bounds = Rect(wheel.center.x - radius, wheel.center.y - radius, 2 * radius, 2 * radius)
            item.value = String(turns(self.state.angle(shaft)), " rev", (" · in mesh" if self.state.is_engaged(shaft) else " · free") if clutch else "")
            item.hint = "Press to toggle clutch; drag to turn" if clutch else "Drag to turn"
            item.checked = clutch and self.state.is_engaged(shaft)
            item.focused = self.focused == item.id
            item.actions = ACTION_INCREMENT | ACTION_DECREMENT | (ACTION_PRESS if clutch else 0)
            packet.semantics.append(item)
        return packet^
