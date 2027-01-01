"""One artist's local drawing, private review and optional paint recovery."""

from moxi.accessibility import AccessibilitySnapshot
from moxi.event import (
    Event, POINTER_DOWN_KIND, POINTER_UP_KIND, CLICK_KIND,
    POINTER_CANCEL_KIND, DRAG_BEGIN_KIND, DROP_KIND, WINDOW_RESIZED_KIND, FOCUS_KIND,
)
from picking import MothPicker, NO_WING
from moxi.frame import FramePacket, SurfaceMetrics
from moxi.geometry import Rect
from moxi.invalidation import INVALIDATE_ALL
from moxi.raster import RasterImage
from moxi.window import WindowConfig
from live import Live, SHARE, PAUSE, RECEIVE
from panel import Panel, IDLE, _button, _label
from replica import LEFT_WING, RIGHT_WING
from session import NO_REQUEST
from view import CONTROL_STRIDE, color_control, Bitmaps, PAPER, WHITE, INK, MUTED, WARNING, swatch
from workspace import (
    A_LEFT, A_RIGHT, A_UNDO, SUGGEST, DISCARD, CONFIRM, REFRESH,
    RESTORE_LEFT, RESTORE_RIGHT, KEEP, PAIR, PREVIEW, PIN, FIRST_PIN,
    SECOND_PIN, TEAL, IRIS, color_name,
)

comptime WIDTH = 540
comptime HEIGHT = 740


def live_config(member: Int) -> WindowConfig:
    var window = WindowConfig(String("Moxi Ink · Artist ", member), WIDTH, HEIGHT)
    window.set_min_size(WIDTH, HEIGHT)
    return window


struct LiveView:
    var bitmaps: Bitmaps
    var input: Panel
    var picker: MothPicker
    var bounds: Rect
    var _picture_press: Bool
    var _preview: Bool
    var shown: Int
    var generation: Int
    var pin_revision: Int
    var last_revision: Int
    var left: Int
    var right: Int
    var _image: RasterImage
    var _stale: Bool
    var _seen: Int

    def __init__(out self, svg: String) raises:
        self.picker = MothPicker(svg)
        self.bounds = Rect(0, 0, 0, 0)
        self._picture_press = False
        self._preview = False
        self.bitmaps = Bitmaps(svg)
        self.input = Panel()
        self.input.focus = A_LEFT
        self.shown = NO_REQUEST
        self.generation = 0
        self.pin_revision = 0
        self.last_revision = 0
        self.left = -1
        self.right = -1
        self._image = RasterImage()
        self._stale = False
        self._seen = 0

    def control_id(self, action: Int) -> Int:
        return color_control(action, self.shown, self.pin_revision, self.last_revision)

    @no_inline
    def respond(mut self, event: Event, ax: AccessibilitySnapshot) -> Int:
        # A picture press can finish only on the same exposed wing.
        # The two accessible wing buttons remain independent targets.
        var kind = event.kind
        if (kind == POINTER_CANCEL_KIND or kind == DRAG_BEGIN_KIND or kind == DROP_KIND
                or kind == WINDOW_RESIZED_KIND or kind == FOCUS_KIND):
            self._picture_press = False
            self.input.pressed = IDLE
        if kind == POINTER_DOWN_KIND or kind == CLICK_KIND:
            self._picture_press = self.bounds.contains(event.position)
            if self._picture_press:
                self.input.pressed = IDLE
                var wing = self.picker.hit(event.position, self.bounds)
                var action = IDLE
                if not self._preview and wing != NO_WING:
                    action = A_LEFT if wing == LEFT_WING else A_RIGHT
                    self.input.focus = action
                if kind == CLICK_KIND:
                    self._picture_press = False
                    return action
                self.input.pressed = action
                return IDLE
        elif kind == POINTER_UP_KIND and self._picture_press:
            self._picture_press = False
            var pressed = self.input.pressed
            self.input.pressed = IDLE
            var hit = self.picker.hit(event.position, self.bounds)
            if not self._preview and ((pressed == A_LEFT and hit == LEFT_WING)
                                     or (pressed == A_RIGHT and hit == RIGHT_WING)):
                return pressed
            return IDLE
        var command = self.input.dispatch(event, ax)
        if command != IDLE and self._picture_press:
            self.input.pressed = IDLE
            self._picture_press = False
        return command % CONTROL_STRIDE

    @no_inline
    def frame(mut self, app: Live, metrics: SurfaceMetrics) raises -> FramePacket:
        var packet = FramePacket(metrics)
        packet.invalidation.invalidate(INVALIDATE_ALL, metrics.bounds())
        packet.scene.append_rect(0, metrics.bounds(), PAPER)
        var x = (metrics.size.width - WIDTH) / 2 + 18
        var y = (metrics.size.height - HEIGHT) / 2
        var pending = app.w.a.pending != NO_REQUEST
        var stale = app.w.a.stale()
        var fresh = pending and not stale
        var preview = fresh and app.w.preview
        var committed = app.w.a.replica.color(LEFT_WING)
        var left = app.w.a.suggested if preview else committed
        var right = app.w.a.replica.color(RIGHT_WING)
        var first = app.w.pins.at(0)
        var second = app.w.pins.at(1)
        var offer_left = app.last.available(LEFT_WING)
        var offer_right = app.last.available(RIGHT_WING)

        var bounds = Rect(x + 144, y + 110, 216, 270)
        if self.bounds.x != bounds.x or self.bounds.y != bounds.y or preview != self._preview:
            self.input.pressed = IDLE
        self.bounds = bounds
        self._preview = preview
        # Never carry a held press across a new review, remote edit or offer.
        if (self.generation != app.generation or self.last_revision != app.last.revision
                or self._seen != app.seen() or self.left != left or self.right != right):
            self.input.pressed = IDLE
        if (self.shown != app.w.a.pending or self._stale != stale
                or self.pin_revision != app.w.pins.revision
                or (self.input.focus % CONTROL_STRIDE == FIRST_PIN and first.rgb == committed)
                or (self.input.focus % CONTROL_STRIDE == SECOND_PIN and second.rgb == committed)):
            self.input.pressed = IDLE
            self.input.focus = color_control(REFRESH if stale else (PREVIEW if fresh else SUGGEST),
                                             app.w.a.pending, app.w.pins.revision, app.last.revision)
        if ((self.last_revision != app.last.revision and self.input.focus % CONTROL_STRIDE in [
                RESTORE_LEFT, RESTORE_RIGHT, KEEP])
                or (self.input.focus % CONTROL_STRIDE == RESTORE_LEFT and not offer_left)
                or (self.input.focus % CONTROL_STRIDE == RESTORE_RIGHT and not offer_right)
                or (self.input.focus % CONTROL_STRIDE == KEEP and not (offer_left or offer_right))):
            self.input.pressed = IDLE
            self.input.focus = color_control(REFRESH if stale else (PREVIEW if fresh else SUGGEST),
                                             app.w.a.pending, app.w.pins.revision, app.last.revision)
        if self.generation != app.generation:
            # After Pause, Return should never restart sharing by surprise.
            self.input.focus = PAUSE if app.online else RECEIVE
        if self.left != left or self.right != right:
            self._image = self.bitmaps.get(left, right)
            self.left = left
            self.right = right
        self.shown = app.w.a.pending
        self._stale = stale
        self.generation = app.generation
        self.pin_revision = app.w.pins.revision
        self.last_revision = app.last.revision
        self._seen = app.seen()
        var focus = self.input.focus
        var down = self.input.pressed

        var paint = TEAL if app.member == 1 else IRIS
        packet.scene.append_rounded_rect(200, Rect(x, y + 18, 16, 16), swatch(paint), 8)
        _label(packet, 201, String("Artist ", app.member, " · ", color_name(paint)),
               Rect(x + 26, y + 6, 161, 38), 22, INK, 700)
        var mode = String("Paused · Share sends history, including colors you undid.")
        if app.online:
            mode = String("Sharing   ·   Sent #", app.sent(), "   ·   Received #", self._seen)
        _label(packet, 202, mode, Rect(x, y + 41, 504, 26), 14, MUTED)
        # Stable locations and distinct keys keep a repeated Pause from
        # restarting publication, even across frames or an AX refresh.
        _button(packet, RECEIVE, "Receive", "G", Rect(x + 183, y + 5, 106, 36),
                focus, down, not app.online)
        _button(packet, PAUSE, "Pause", "U", Rect(x + 297, y + 5, 98, 36),
                focus, down, app.online, app.online)
        _button(packet, SHARE, "Share", "C", Rect(x + 403, y + 5, 101, 36),
                focus, down, not app.online, not app.online)

        packet.scene.append_rounded_rect(203, Rect(x, y + 73, 504, 363), WHITE, 16)
        _label(packet, 204, "Private preview" if preview else "Click an upper wing",
               Rect(x + 17, y + 78, 188, 34), 17, WARNING if preview else INK, 650)
        _label(packet, 205, String("Left · ", color_name(left), "     Right · ", color_name(right)),
               Rect(x + 268, y + 78, 224, 34), 15, MUTED, 500, True)
        packet.scene.append_bitmap(206, self.bounds, self._image)
        _button(packet, A_LEFT, "Left wing", "Q", Rect(x + 14, y + 385, 162, 38), focus, down)
        _button(packet, A_RIGHT, "Right wing", "W", Rect(x + 184, y + 385, 164, 38), focus, down)
        _button(packet, A_UNDO, "Undo", "Z", Rect(x + 356, y + 385, 134, 38), focus, down)

        packet.scene.append_rounded_rect(207, Rect(x, y + 448, 504, 205), WHITE, 16)
        _label(packet, 208, "Color assistant", Rect(x + 16, y + 459, 163, 38), 18, INK, 650)
        _button(packet, PAIR, "Pair colors", "D", Rect(x + 181, y + 459, 136, 38),
                focus, down, not pending)
        _button(packet, self.control_id(PREVIEW), "Show original" if preview else "Preview", "V",
                Rect(x + 325, y + 459, 165, 38), focus, down, fresh)
        var detail = String("Suggest a new left wing color or pair it with the right.")
        if pending:
            packet.scene.append_rounded_rect(209, Rect(x + 17, y + 507, 24, 24),
                                             swatch(app.w.a.suggested), 6)
            detail = String("Left wing from ", color_name(app.w.a.observed), " to ",
                            color_name(app.w.a.suggested))
            if app.w.a.paired:
                detail += " · based on both wings"
            if stale:
                var a = app.w.a.changed(LEFT_WING)
                var b = app.w.a.changed(RIGHT_WING)
                var cause = String("Both wings" if a and b else ("Left wing" if a else "Right wing"))
                detail = String(cause, " changed · refresh ", color_name(app.w.a.suggested))
        _label(packet, 210, detail, Rect(x + Float32(51 if pending else 17), y + 499, 437, 40),
               15, WARNING if stale else MUTED)
        # Refresh and Accept occupy different positions even across two clicks.
        _button(packet, self.control_id(REFRESH if stale else SUGGEST), "Refresh" if stale else "Suggest",
                "R" if stale else "P", Rect(x + 14, y + 542, 114, 38),
                focus, down, not fresh, not fresh)
        _button(packet, self.control_id(DISCARD), "Reject", "X", Rect(x + 135, y + 542, 101, 38),
                focus, down, pending)
        _button(packet, self.control_id(CONFIRM), "Accept", "A", Rect(x + 243, y + 542, 105, 38),
                focus, down, fresh, fresh)
        var label = String("Pin color")
        if self.pin_revision >= 2:
            label = String("Replace ", 1 + self.pin_revision % 2)
        _button(packet, self.control_id(PIN), label, "S", Rect(x + 355, y + 542, 135, 38), focus, down,
                fresh and self.shown != first.id and self.shown != second.id)

        _label(packet, 211, "Private pins", Rect(x + 17, y + 598, 99, 38), 15, MUTED, 600)
        for i in range(2):
            var pin = app.w.pins.at(i)
            var enabled = pin.id != NO_REQUEST and pin.rgb != committed
            var start = x + 114 + Float32(i * 193)
            var name = String("Empty")
            if pin.id != NO_REQUEST:
                packet.scene.append_rounded_rect(212 + i, Rect(start, y + 605, 24, 24),
                                                 swatch(pin.rgb), 6)
                var verb = String("Current " if not enabled else ("Retry " if pin.changed(app.w.a) else "Try "))
                name = verb + color_name(pin.rgb)
            _button(packet, self.control_id(FIRST_PIN if i == 0 else SECOND_PIN), name, String(i + 1),
                    Rect(start + 29, y + 598, 154, 38), focus, down, enabled)

        _label(packet, 214, app.w.status, Rect(x, y + 657, 504, 34), 15, INK)
        if offer_left:
            _button(packet, self.control_id(RESTORE_LEFT), String("Left to ", color_name(app.last.color(LEFT_WING))),
                    "L", Rect(x, y + 692, 162, 38), focus, down)
        if offer_right:
            _button(packet, self.control_id(RESTORE_RIGHT), String("Right to ", color_name(app.last.color(RIGHT_WING))),
                    "H", Rect(x + 170, y + 692, 166, 38), focus, down)
        if offer_left or offer_right:
            _button(packet, self.control_id(KEEP), "Keep current", "M", Rect(x + 344, y + 692, 160, 38), focus, down)
        else:
            _label(packet, 215, "Tab moves focus. Return activates the focused button.",
                   Rect(x, y + 690, 504, 32), 14, MUTED)
        return packet^
