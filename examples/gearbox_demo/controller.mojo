"""Portable input and frame production used by the native executable and tests."""

from std.math import atan2, sqrt, round
from moxi.geometry import Point, Rect, Size
from moxi.event import *
from moxi.history import History, HistoryMode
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
comptime KEY_Z = 122


def distance(a: Point, b: Point) -> Float32:
    var dx = a.x - b.x
    var dy = a.y - b.y
    return sqrt(dx * dx + dy * dy)


struct Gearbox:
    var state: GearboxState
    var history: History[GearboxState]
    var captured: Int
    var origin: Point
    var last_angle: Float64
    var has_angle: Bool
    var dragging: Bool
    var drag_edit: Bool
    var pressed: Int
    var focused: Int
    var redo_branch: Int
    var size: Size
    var session_status: String

    def __init__(out self) raises:
        self.state = GearboxState()
        self.history = History[GearboxState](mode=HistoryMode.TREE)
        self.captured = NO_SHAFT
        self.origin = Point(0, 0)
        self.last_angle = 0
        self.has_angle = False
        self.dragging = False
        self.drag_edit = False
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

    def finish_capture(mut self) raises -> Bool:
        """Cancellation and close retain turns already made as one undo step."""
        self.captured = NO_SHAFT
        self.has_angle = False
        self.dragging = False
        self.pressed = NO_CONTROL
        if self.drag_edit:
            self.drag_edit = False
            return self.history.commit(self.state)
        return False

    def turn_edit(mut self, shaft: Shaft, delta: Float64, label: String) raises -> Bool:
        _ = self.finish_capture()
        self.history.begin(self.state, label)
        self.state.turn(shaft, delta)
        self.redo_branch = NO_BRANCH
        return self.history.commit(self.state)

    def activate(mut self, id: Int) raises -> Bool:
        var finalized = self.finish_capture()
        if id == REDO_BRANCH_ID:
            var branches = self.history.redo_branches(self.state)
            if len(branches) < 2: return finalized
            self.redo_branch = 0 if self.redo_branch == NO_BRANCH else (self.redo_branch + 1) % len(branches)
            return True
        if id == UNDO_ID or id == REDO_ID:
            var changed: Bool
            if id == UNDO_ID:
                changed = self.history.undo(self.state)
            elif self.redo_branch == NO_BRANCH:
                changed = self.history.redo(self.state)
            else:
                changed = self.history.redo(self.state, self.redo_branch)
            if changed: self.redo_branch = NO_BRANCH
            return changed or finalized
        if id == CRANK_ID:
            return self.turn_edit(Shaft.INPUT, PI / 2, "Crank quarter turn") or finalized
        if id == SHIFT_ID or id == ZERO_ID:
            self.redo_branch = NO_BRANCH
            if id == SHIFT_ID:
                return self.history.edit(self.state, "Shift ratio", GearboxState.shift) or finalized
            return self.history.edit(self.state, "Zero shafts", GearboxState.zero) or finalized
        if id == SHAFT_ID_BASE + Shaft.OUTPUT.value or id == SHAFT_ID_BASE + Shaft.AUX.value:
            var shaft = Shaft(id - SHAFT_ID_BASE)
            self.history.begin(self.state, String("Toggle ", shaft.name(), " clutch"))
            _ = self.state.toggle(shaft)
            self.redo_branch = NO_BRANCH
            return self.history.commit(self.state) or finalized
        return finalized

    def focus_next(mut self, backward: Bool) raises:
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
        if event.kind == WINDOW_RESIZED_KIND:
            _ = self.finish_capture()
            self.size = event.size
            return True
        if event.kind == POINTER_CANCEL_KIND:
            var active = self.captured != NO_SHAFT or self.pressed != NO_CONTROL
            return self.finish_capture() or active
        if event.kind == FOCUS_KIND:
            self.focused = event.target
            return True
        if event.kind == ACTION_KIND:
            if event.target >= SHAFT_ID_BASE and event.target < SHAFT_ID_BASE + 4:
                var shaft = Shaft(event.target - SHAFT_ID_BASE)
                if event.action_id == ACTION_INCREMENT:
                    return self.turn_edit(shaft, PI / 12, String("Turn ", shaft.name()))
                if event.action_id == ACTION_DECREMENT:
                    return self.turn_edit(shaft, -PI / 12, String("Turn ", shaft.name()))
            return self.activate(event.target)
        if event.kind == KEY_DOWN_KIND:
            if event.key == KEY_TAB:
                self.focus_next((event.modifiers & MOD_SHIFT) != 0)
                return True
            if event.key == KEY_ESCAPE: return self.finish_capture()
            if event.key == KEY_Z and (event.modifiers & MOD_COMMAND) != 0:
                return self.activate(REDO_ID if (event.modifiers & MOD_SHIFT) != 0 else UNDO_ID)
            if event.key == KEY_ENTER or event.key == KEY_SPACE:
                return self.activate(self.focused)
            return False
        if event.kind == POINTER_DOWN_KIND:
            _ = self.finish_capture()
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
                if self.hit_control(event.position) == id: _ = self.activate(id)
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
                    if not self.drag_edit:
                        self.history.begin(self.state, String("Turn ", shaft.name(), " gear"))
                        self.drag_edit = True
                        self.redo_branch = NO_BRANCH
                    self.state.turn(shaft, delta)
                    changed = True
            self.has_angle = angular
            self.last_angle = angle
        elif finish and d <= radius and (shaft == Shaft.OUTPUT or shaft == Shaft.AUX):
            changed = self.activate(SHAFT_ID_BASE + shaft.value)
        if finish:
            _ = self.finish_capture()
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
