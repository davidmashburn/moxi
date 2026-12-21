"""Scratchpad presentation only. Submit panel.frame(state, window.metrics())
with moxi.frame.submit_frame and NativeFrameRenderer. Pass each poll_event()
to panel.dispatch(event, packet.semantics). Apply returned intents in the host
and refresh the packet after input (including focus changes) or model changes.
"""

from std.collections import List
from moxi.accessibility import (
    ACTION_PRESS, ROLE_BUTTON, ROLE_LABEL, AccessibilitySnapshot, Semantics,
)
from moxi.event import (
    ACTION_KIND, CLICK_KIND, DRAG_BEGIN_KIND, DROP_KIND, Event, KEY_DOWN_KIND,
    KEY_TAB, MOD_SHIFT, POINTER_CANCEL_KIND, POINTER_DOWN_KIND, POINTER_UP_KIND,
    TEXT_INPUT_KIND,
)
from moxi.frame import FramePacket, SurfaceMetrics
from moxi.geometry import Rect, Size
from moxi.invalidation import INVALIDATE_ALL
from moxi.label_font import label_ink
from moxi.palette import Color
from moxi.scene import SCENE_TEXT, Scene
from moxi.scene_text import (
    SceneTextStyle, TEXT_ALIGN_CENTER, TEXT_ALIGN_START, TEXT_BASELINE_MIDDLE,
)
from moxi.software import SoftwareSceneRenderer
from moxi.window import WindowConfig


# Stable AX button ids double as host intents. Never treat them as grants.
comptime IDLE = 0
comptime SET_SEVEN = 1
comptime PROPOSE = 2
comptime ACCEPT = 3
comptime REJECT = 4
comptime RESET = 5
comptime REOPEN = 6
# Label ids for semantic inspection. Offsets are zero-based in display order.
comptime REVISION = 11
comptime PEER = 12
comptime SAVE_STATUS = 13
comptime VALUE_BASE = 30
comptime METRIC_NAME_BASE = 40
comptime METRIC_BASE = 50
comptime PROPOSAL = 61
comptime OBSERVED = 62
comptime DIAGNOSTIC = 64
comptime WIDTH = 840
comptime HEIGHT = 600

comptime _INK = Color(0.09, 0.16, 0.24, 1)
comptime _MUTED = Color(0.32, 0.39, 0.46, 1)
comptime _PAPER = Color(0.95, 0.96, 0.97, 1)
comptime _WHITE = Color(1, 1, 1, 1)
comptime _RULE = Color(0.84, 0.88, 0.90, 1)
comptime _TEAL = Color(0.02, 0.42, 0.39, 1)
comptime _MINT = Color(0.86, 0.96, 0.92, 1)
comptime _BLUE = Color(0.16, 0.36, 0.85, 1)


def window_config() -> WindowConfig:
    var config = WindowConfig("Moxi · Collaborative scratchpad", WIDTH, HEIGHT)
    config.set_min_size(WIDTH, HEIGHT)
    return config


struct PanelState(Copyable):
    """Display strings come from the host, including the observed revision
    and inputs in observed. Empty sum_squares means the phrase is absent.
    Metrics in order: sum, mean, mean of squares, maximum.
    """

    var values: List[Int]
    var metrics: List[String]
    var revision: String
    var offline: Bool
    var saved: Bool
    var peer: String
    var sum_squares: String
    var pending: Bool
    var author: String
    var observed: String
    var diagnostic: String

    def __init__(
        out self, var values: List[Int], var metrics: List[String],
        revision: String, saved: Bool, peer: String,
    ):
        self.values = values^
        self.metrics = metrics^
        self.revision = revision
        self.offline = False
        self.saved = saved
        self.peer = peer
        self.sum_squares = ""
        self.pending = False
        self.author = ""
        self.observed = ""
        self.diagnostic = ""


def _text(
    mut scene: Scene, id: Int, text: String, box: Rect, size: Float32,
    color: Color, weight: Int = 500, center: Bool = False,
):
    var anchor = box
    if center:
        anchor.x += box.width / 2
    anchor.height /= 2
    scene.push_clip(id, box)
    scene.append_text_styled(
        id, text, anchor, color,
        SceneTextStyle(size=size, weight=weight, anchored=True,
                       align=TEXT_ALIGN_CENTER if center else TEXT_ALIGN_START,
                       baseline=TEXT_BASELINE_MIDDLE),
    )
    scene.pop_clip(id)


def _label(
    mut packet: FramePacket, id: Int, text: String, box: Rect, size: Float32,
    color: Color = _INK, weight: Int = 500, center: Bool = False,
):
    var node = Semantics(id, ROLE_LABEL, text)
    node.bounds = box
    packet.semantics.append(node)
    _text(packet.scene, id, text, box, size, color, weight, center)


def _button(
    mut packet: FramePacket, id: Int, name: String, shortcut: String,
    box: Rect, focus: Int, pressed: Int, enabled: Bool = True, primary: Bool = False,
):
    var node = Semantics(id, ROLE_BUTTON, name)
    node.bounds = box
    node.enabled = enabled
    node.hint = shortcut
    node.focused = focus == id and enabled
    if enabled:
        node.set_actions(ACTION_PRESS)
    packet.semantics.append(node)
    if node.focused:
        packet.scene.append_rounded_rect(
            id, Rect(box.x - 3, box.y - 3, box.width + 6, box.height + 6), _BLUE, 11,
        )
        packet.scene.append_rounded_rect(
            id, Rect(box.x - 1, box.y - 1, box.width + 2, box.height + 2), _WHITE, 9,
        )
    var fill = _TEAL if primary else _WHITE
    var ink = _WHITE if primary else _INK
    if not enabled:
        fill = _PAPER
        ink = _MUTED
    elif pressed == id:
        fill = _INK
        ink = _WHITE
    packet.scene.append_rounded_rect(id, box, fill, 8)
    var caption = Rect(box.x + 4, box.y, box.width - 36, box.height)
    var keycap = Rect(box.x + box.width - 31, box.y + (box.height - 22) / 2, 22, 22)
    var tint = Color(ink.red, ink.green, ink.blue, Float32(0.16 if primary and enabled else 0.09))
    packet.scene.append_rounded_rect(id, keycap, tint, 5)
    _text(packet.scene, id, name, caption, 14, ink, 600, True)
    _text(packet.scene, id, shortcut, keycap, 12, ink, 650, True)


struct Panel:
    var focus: Int
    var pressed: Int
    var revision: String

    def __init__(out self):
        self.focus = SET_SEVEN
        self.pressed = IDLE
        self.revision = ""

    def dispatch(mut self, event: Event, ax: AccessibilitySnapshot) -> Int:
        """Use the last published snapshot for hit tests, tab order and actions."""
        var target = IDLE
        if event.kind == POINTER_CANCEL_KIND or event.kind == DRAG_BEGIN_KIND or event.kind == DROP_KIND:
            self.pressed = IDLE
        elif event.kind == POINTER_DOWN_KIND or event.kind == POINTER_UP_KIND or event.kind == CLICK_KIND:
            for node in ax.nodes:
                if node.supports_action(ACTION_PRESS) and node.bounds.contains(event.position):
                    target = node.id
                    break
            var previous = self.pressed
            self.pressed = IDLE
            if event.kind == POINTER_DOWN_KIND:
                self.pressed = target
                if target != IDLE:
                    self.focus = target
                return IDLE
            if event.kind == POINTER_UP_KIND and previous != target:
                return IDLE
        elif event.kind == ACTION_KIND and event.action_id == ACTION_PRESS:
            target = event.target
        elif event.kind == KEY_DOWN_KIND or event.kind == TEXT_INPUT_KIND:
            if event.modifiers & ~MOD_SHIFT:
                return IDLE
            if event.kind == KEY_DOWN_KIND and event.key == KEY_TAB:
                var order = List[Int]()
                var current = 0
                for node in ax.nodes:
                    if node.supports_action(ACTION_PRESS):
                        if node.id == self.focus:
                            current = len(order)
                        order.append(node.id)
                if order:
                    var step = -1 if event.modifiers & MOD_SHIFT else 1
                    self.focus = order[(current + step + len(order)) % len(order)]
                return IDLE
            if event.key_repeat:
                return IDLE
            if event.is_activation():
                target = self.focus
            else:
                for node in ax.nodes:
                    if node.supports_action(ACTION_PRESS) and node.hint.count_codepoints() == 1:
                        if event.kind == TEXT_INPUT_KIND and event.text.upper() == node.hint:
                            target = node.id
                        elif event.kind == KEY_DOWN_KIND and (
                            event.key == ord(node.hint) or event.key == ord(node.hint.lower())
                        ):
                            target = node.id
        if target != IDLE and ax.node_for_id(target).supports_action(ACTION_PRESS):
            self.focus = target
            return target
        return IDLE

    def frame(
        mut self, state: PanelState,
        metrics: SurfaceMetrics = SurfaceMetrics(Size(WIDTH, HEIGHT)),
    ) raises -> FramePacket:
        if len(state.values) != 5 or len(state.metrics) != 4:
            raise Error("Scratchpad requires five values and four metrics")
        # A pointer gesture cannot authorize a change to a newer revision.
        # The same enabled button may be under the pointer after refresh.
        if self.revision != state.revision:
            self.pressed = IDLE
            self.revision = state.revision
        var editable = not state.offline and state.values[2] == 3
        var can_propose = not state.offline and not state.pending and not state.sum_squares
        var can_review = not state.offline and state.pending
        if state.offline:
            self.focus = REOPEN
            self.pressed = IDLE
        elif (self.focus == SET_SEVEN and not editable) or (
            self.focus == PROPOSE and not can_propose
        ) or ((self.focus == ACCEPT or self.focus == REJECT) and not state.pending):
            # Never move focus onto approval or reset as a side effect.
            self.focus = REJECT if state.pending else (PROPOSE if can_propose else REOPEN)
        if self.pressed != self.focus:
            self.pressed = IDLE

        var packet = FramePacket(metrics)
        packet.invalidation.invalidate(INVALIDATE_ALL, metrics.bounds())
        packet.scene.append_rect(0, metrics.bounds(), _PAPER)
        var x = (metrics.size.width - WIDTH) / 2 + 28
        var y = (metrics.size.height - HEIGHT) / 2
        var w = Float32(WIDTH - 56)
        _label(packet, 10, "Shared scratchpad", Rect(x, y + 16, 300, 42), 26, _INK, 700)
        _label(packet, REVISION, "Revision " + state.revision, Rect(x + 324, y + 23, 136, 28), 14, _MUTED)
        _label(packet, PEER, state.peer, Rect(x + 462, y + 23, 210, 28), 14, _MUTED)
        var badge = Rect(x + w - 100, y + 22, 100, 30)
        var saved = state.saved and not state.offline
        var status_text = "Saved" if saved else "Unsaved"
        packet.scene.append_rounded_rect(13, badge, _MINT if saved else _WHITE, 15)
        _label(packet, SAVE_STATUS, "Offline" if state.offline else status_text, badge, 14,
               _TEAL if saved else _INK, 600, True)

        packet.scene.append_rounded_rect(20, Rect(x, y + 74, w, 146), _WHITE, 16)
        _label(packet, 21, "Shared values", Rect(x + 20, y + 89, 200, 32), 17, _INK, 650)
        _button(packet, SET_SEVEN, "Set third to 7", "7", Rect(x + w - 176, y + 87, 156, 36),
                self.focus, self.pressed, editable, True)
        for i in range(5):
            var cell = Rect(x + 20 + Float32(i) * 151, y + 136, 140, 64)
            packet.scene.append_rounded_rect(30 + i, cell, _MINT if i == 2 else _PAPER, 10)
            _label(packet, VALUE_BASE + i, String(state.values[i]), cell, 30,
                   _TEAL if i == 2 else _INK, 650, True)

        var names: List[String] = ["Sum", "Mean", "Mean of squares", "Maximum", "Sum of squares"]
        var count = 5 if state.sum_squares else 4
        var stride = w / Float32(count)
        for i in range(count):
            var left = x + Float32(i) * stride
            var value = state.metrics[i] if i < 4 else state.sum_squares
            var color = _TEAL if i == 4 else _INK
            if i > 0:
                packet.scene.append_rect(40 + i, Rect(left, y + 246, 1, 54), _RULE)
            _label(packet, METRIC_NAME_BASE + i, names[i], Rect(left, y + 237, stride, 26), 14, _MUTED, 500, True)
            _label(packet, METRIC_BASE + i, value, Rect(left, y + 262, stride, 44), 28, color, 650, True)

        packet.scene.append_rounded_rect(60, Rect(x, y + 326, w, 186), _WHITE, 16)
        var title = "Add sum of squares"
        var detail = "Request a proposal to review the current inputs."
        if state.offline:
            title = "History unavailable"
            detail = "Showing the last verified values. Editing is paused."
        elif state.pending:
            title = "Add sum of squares   /   " + state.author
            detail = "Observed " + state.observed
        elif state.sum_squares:
            title = "Sum of squares added"
            detail = "The result appears alongside the four original metrics."
        _label(packet, PROPOSAL, title, Rect(x + 20, y + 340, w - 40, 30), 18, _INK, 650)
        _label(packet, OBSERVED, detail, Rect(x + 20, y + 373, w - 40, 24), 15, _MUTED)
        _button(packet, PROPOSE, "Propose", "P", Rect(x + 20, y + 411, 136, 38),
                self.focus, self.pressed, can_propose, True)
        _button(packet, ACCEPT, "Accept", "A", Rect(x + w - 280, y + 411, 124, 38),
                self.focus, self.pressed, can_review, True)
        _button(packet, REJECT, "Reject", "X", Rect(x + w - 144, y + 411, 124, 38),
                self.focus, self.pressed, can_review)
        packet.scene.append_rect(63, Rect(x + 20, y + 464, w - 40, 1), _RULE)
        var status = "Awaiting review" if state.pending else "No proposal pending"
        _label(packet, DIAGNOSTIC, state.diagnostic if state.diagnostic else status,
               Rect(x + 20, y + 472, w - 40, 28), 14, _INK)
        _label(packet, 70, "Tab to move focus     Enter to activate", Rect(x, y + 536, 430, 38), 14, _MUTED)
        _button(packet, RESET, "Reset", "R", Rect(x + w - 244, y + 536, 108, 38),
                self.focus, self.pressed, not state.offline)
        _button(packet, REOPEN, "Reopen", "O", Rect(x + w - 124, y + 536, 124, 38),
                self.focus, self.pressed)
        return packet^


def headless(packet: FramePacket) raises -> SoftwareSceneRenderer:
    """Rasterize the same logical frame using Moxi's deterministic bitmap font.
    SoftwareSceneRenderer otherwise skips system font commands entirely.
    """
    var surface = SoftwareSceneRenderer(Int(packet.metrics.size.width), Int(packet.metrics.size.height))
    surface.begin_scene()
    for cmd in packet.scene.commands:
        if cmd.kind != SCENE_TEXT:
            surface.draw_scene_command(cmd)
            continue
        var scale = Float32(max(1, Int(cmd.text_style.size / 9)))
        var left = cmd.bounds.x
        if cmd.text_style.align == TEXT_ALIGN_CENTER:
            left -= Float32(cmd.text.count_codepoints() * 7 - 2) * scale / 2
        var top = cmd.bounds.y + cmd.bounds.height - 3.5 * scale
        for dot in label_ink(cmd.text, 0, 0):
            surface.fill_rect(Rect(left + dot.x * scale, top + dot.y * scale, scale, scale), cmd.fill)
    surface.end_scene()
    return surface^
