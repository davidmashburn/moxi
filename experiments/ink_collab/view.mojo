"""Native experiment using the scratchpad's accessible controls and navigation."""

from moxi.accessibility import AccessibilitySnapshot
from moxi.event import Event
from moxi.frame import FramePacket, SurfaceMetrics
from moxi.geometry import Rect
from moxi.invalidation import INVALIDATE_ALL
from moxi.palette import Color
from moxi.raster import RasterImage
from moxi.window import WindowConfig
from panel import Panel, IDLE, _button, _label
from session import Editor, NO_REQUEST
from replica import LEFT_WING, RIGHT_WING
from moth import project_moth
from moth_scene import moth_bitmap
from workspace import (
    Workspace, A_LEFT, A_RIGHT, A_UNDO, B_LEFT, B_RIGHT, B_UNDO,
    LINK, SUGGEST, DISCARD, CONFIRM, TEAL, IRIS, color_name,
    REFRESH, RESTORE_LEFT, RESTORE_RIGHT, KEEP, PAIR, PREVIEW, PIN, FIRST_PIN, SECOND_PIN,
)

comptime WIDTH = 900
comptime HEIGHT = 744
comptime PAPER = Color(0.945, 0.948, 0.93, 1)
comptime WHITE = Color(1, 1, 1, 1)
comptime INK = Color(0.12, 0.16, 0.22, 1)
comptime MUTED = Color(0.32, 0.36, 0.42, 1)
comptime WARNING = Color(0.67, 0.21, 0.11, 1)


# Stable commands fit in the low byte. A retained native button must refer
# to the same suggestion, pin contents or recovery offer on every redraw.
# Only unpack controls after Panel validates the complete ID against the
# current enabled accessibility nodes.
comptime CONTROL_STRIDE = 256


def color_control(action: Int, request: Int, pins: Int, offers: Int) -> Int:
    if action in [CONFIRM, DISCARD, PIN, PREVIEW, REFRESH]:
        return (request + 1) * CONTROL_STRIDE + action
    if action in [FIRST_PIN, SECOND_PIN]:
        return (pins + 1) * CONTROL_STRIDE + action
    if action in [RESTORE_LEFT, RESTORE_RIGHT, KEEP]:
        return (offers + 1) * CONTROL_STRIDE + action
    return action


def config() -> WindowConfig:
    var window = WindowConfig("Moxi Ink · Shared colors", WIDTH, HEIGHT)
    window.set_min_size(WIDTH, HEIGHT)
    return window


def swatch(rgb: Int) -> Color:
    return Color(Float32(rgb >> 16) / 255, Float32((rgb >> 8) & 255) / 255,
                 Float32(rgb & 255) / 255, 1)


comptime MAX_BITMAPS = 4


@fieldwise_init
struct Bitmap(ImplicitlyCopyable):
    var left: Int
    var right: Int
    var image: RasterImage


struct Bitmaps:
    """Private to one view with a fixed base drawing, scale and renderer."""
    var svg: String
    var entries: List[Bitmap]
    var next_slot: Int
    var renders: Int
    var hits: Int

    def __init__(out self, svg: String):
        self.svg = svg
        self.entries = List[Bitmap](capacity=MAX_BITMAPS)
        self.next_slot = 0
        self.renders = 0
        self.hits = 0

    @no_inline
    def get(mut self, left: Int, right: Int) raises -> RasterImage:
        for bitmap in self.entries:
            if bitmap.left == left and bitmap.right == right:
                self.hits += 1
                return bitmap.image.copy()
        var image = moth_bitmap(project_moth(self.svg, left, right), 0.60)
        self.renders += 1
        var entry = Bitmap(left, right, image.copy())
        if len(self.entries) < MAX_BITMAPS:
            self.entries.append(entry^)
        else:
            self.entries[self.next_slot] = entry^
            self.next_slot = (self.next_slot + 1) % MAX_BITMAPS
        return image^


struct Drawing:
    var left: Int
    var right: Int
    var image: RasterImage

    def __init__(out self):
        self.left = -1
        self.right = -1
        self.image = RasterImage()

    @no_inline
    def render(mut self, mut frame: FramePacket, mut bitmaps: Bitmaps, editor: Editor,
               x: Float32, y: Float32, first: Bool, input: Panel, preview: Bool = False) raises:
        var left = editor.suggested if preview else editor.replica.color(LEFT_WING)
        var right = editor.replica.color(RIGHT_WING)
        if self.left != left or self.right != right:
            self.image = bitmaps.get(left, right)
            self.left = left
            self.right = right
        var base = 200 if first else 210
        frame.scene.append_rounded_rect(base, Rect(x, y, 416, 418), WHITE, 16)
        var rgb = TEAL if first else IRIS
        frame.scene.append_rounded_rect(base, Rect(x + 18, y + 17, 14, 14), swatch(rgb), 7)
        _label(frame, base + 1, "A · Private preview" if preview else ("Artist A" if first else "Artist B"),
               Rect(x + 42, y + 6, 193, 36), 17, WARNING if preview else INK, 650)
        _label(frame, base + 2, String(color_name(left), "  /  ", color_name(right)),
               Rect(x + 235, y + 6, 165, 36), 14, MUTED, 500, True)
        frame.scene.append_bitmap(base + 3, Rect(x + 83, y + 42, 250, 313), self.image)
        _button(frame, A_LEFT if first else B_LEFT, "Left wing", "Q" if first else "J",
                Rect(x + 14, y + 364, 132, 38), input.focus, input.pressed)
        _button(frame, A_RIGHT if first else B_RIGHT, "Right wing", "W" if first else "K",
                Rect(x + 148, y + 364, 140, 38), input.focus, input.pressed)
        _button(frame, A_UNDO if first else B_UNDO, "Undo", "Z" if first else "U",
                Rect(x + 290, y + 364, 112, 38), input.focus, input.pressed)


struct View:
    var bitmaps: Bitmaps
    var input: Panel
    var first: Drawing
    var second: Drawing
    var shown: Int
    var stale: Bool
    var generation: Int
    var pin_revision: Int

    def __init__(out self, svg: String):
        self.bitmaps = Bitmaps(svg)
        self.input = Panel()
        self.input.focus = A_LEFT
        self.first = Drawing()
        self.second = Drawing()
        self.shown = NO_REQUEST
        self.stale = False
        self.generation = 0
        self.pin_revision = 0

    def control_id(self, action: Int) -> Int:
        return color_control(action, self.shown, self.pin_revision, self.generation)

    def respond(mut self, event: Event, ax: AccessibilitySnapshot) -> Int:
        return self.input.dispatch(event, ax) % CONTROL_STRIDE

    @no_inline
    def frame(mut self, app: Workspace, metrics: SurfaceMetrics) raises -> FramePacket:
        var packet = FramePacket(metrics)
        packet.invalidation.invalidate(INVALIDATE_ALL, metrics.bounds())
        packet.scene.append_rect(0, metrics.bounds(), PAPER)
        var x = (metrics.size.width - WIDTH) / 2 + 24
        var y = (metrics.size.height - HEIGHT) / 2
        var pending = app.a.pending != NO_REQUEST
        var stale = app.a.stale()
        if self.pin_revision != app.pins.revision:
            self.input.pressed = IDLE
            self.pin_revision = app.pins.revision
            self.input.focus = self.control_id(PREVIEW) if pending and not stale else SUGGEST
        if self.generation != app.generation:
            self.input.pressed = IDLE
            self.generation = app.generation
        if self.shown != app.a.pending or self.stale != stale:
            self.stale = stale
            self.input.pressed = IDLE
            self.shown = app.a.pending
            self.input.focus = self.control_id(REFRESH if stale else (PREVIEW if pending else SUGGEST))
        if (self.input.focus % CONTROL_STRIDE == RESTORE_LEFT and not app.left.available
                or self.input.focus % CONTROL_STRIDE == RESTORE_RIGHT and not app.right.available
                or self.input.focus % CONTROL_STRIDE == KEEP and not app.choosing()):
            self.input.focus = LINK
            self.input.pressed = IDLE
        var committed = app.a.replica.color(LEFT_WING)
        var first_pin = app.pins.at(0)
        var second_pin = app.pins.at(1)
        if ((self.input.focus % CONTROL_STRIDE == FIRST_PIN and first_pin.rgb == committed)
                or (self.input.focus % CONTROL_STRIDE == SECOND_PIN and second_pin.rgb == committed)):
            self.input.pressed = IDLE
            self.input.focus = self.control_id(REFRESH if stale else (PREVIEW if pending else SUGGEST))
        var focus = self.input.focus
        var down = self.input.pressed
        _label(packet, 301, "Shared colors", Rect(x, y + 13, 300, 48), 28, INK, 700)
        _label(packet, 302, "Connected" if app.connected else "Offline",
               Rect(x + 540, y + 18, 135, 38), 15, MUTED, 600, True)
        _button(packet, LINK, "Disconnect" if app.connected else "Connect", "C",
                Rect(x + 680, y + 18, 172, 38), focus, down, True, True)
        self.first.render(packet, self.bitmaps, app.a, x, y + 73, True, self.input, app.preview)
        self.second.render(packet, self.bitmaps, app.b, x + 436, y + 73, False, self.input)
        packet.scene.append_rounded_rect(303, Rect(x, y + 508, 852, 168), WHITE, 16)
        var title = String("Color assistant")
        if pending and app.a.paired:
            title += " · based on both wings"
        _label(packet, 304, title, Rect(x + 18, y + 518, 396, 35), 18, INK, 650)
        _button(packet, PAIR, "Pair colors", "D", Rect(x + 440, y + 519, 152, 38),
                focus, down, not pending)
        _button(packet, self.control_id(PREVIEW), "Show original" if app.preview else "Preview in A", "V",
                Rect(x + 603, y + 519, 231, 38), focus, down, pending and not stale)
        var detail = String("Suggest a new color for A’s left wing.")
        if pending:
            packet.scene.append_rounded_rect(305, Rect(x + 18, y + 577, 24, 24),
                                             swatch(app.a.suggested), 6)
            detail = String("A’s left wing from ", color_name(app.a.observed), " to ",
                            color_name(app.a.suggested))
            if stale:
                var left_changed = app.a.changed(LEFT_WING)
                var right_changed = app.a.changed(RIGHT_WING)
                var cause = String("Both wings" if left_changed and right_changed else (
                    "Left wing" if left_changed else "Right wing"))
                detail = String(cause, " changed · refresh ", color_name(app.a.suggested))
        _label(packet, 306, detail, Rect(x + Float32(52 if pending else 18), y + 568, 385, 42),
               15, WARNING if stale else MUTED)
        # A second click on Refresh must never approve the replacement.
        if stale:
            _button(packet, self.control_id(REFRESH), "Refresh", "R", Rect(x + 440, y + 570, 130, 38),
                    focus, down, True, True)
        else:
            _button(packet, SUGGEST, "Suggest", "P", Rect(x + 440, y + 570, 130, 38),
                    focus, down, not pending, not pending)
        _button(packet, self.control_id(DISCARD), "Reject", "X", Rect(x + 576, y + 570, 120, 38),
                focus, down, pending)
        _button(packet, self.control_id(CONFIRM), "Accept", "A", Rect(x + 702, y + 570, 132, 38),
                focus, down, pending and not stale, pending and not stale)
        _label(packet, 308, "Pins · this window only", Rect(x + 18, y + 623, 196, 38),
               15, MUTED, 600)
        var pin_label = String("Pin color")
        if self.pin_revision >= 2:
            pin_label = String("Replace ", 1 + self.pin_revision % 2)
        _button(packet, self.control_id(PIN), pin_label, "S", Rect(x + 213, y + 623, 151, 38), focus, down,
                pending and not stale and self.shown != first_pin.id and self.shown != second_pin.id)
        for i in range(2):
            var pin = app.pins.at(i)
            var label = String("Empty")
            var enabled = pin.id != NO_REQUEST and pin.rgb != committed
            var start = x + 398 + Float32(i * 231)
            if pin.id != NO_REQUEST:
                packet.scene.append_rounded_rect(309 + i, Rect(start, y + 630, 24, 24),
                                                 swatch(pin.rgb), 6)
                var verb = String("Current " if not enabled else ("Retry " if pin.changed(app.a) else "Try "))
                label = verb + color_name(pin.rgb)
            _button(packet, self.control_id(FIRST_PIN if i == 0 else SECOND_PIN), label, String(i + 1),
                    Rect(start + 30, y + 623, 175, 38), focus, down, enabled)
        var width: Float32 = 320 if app.choosing() else 852
        _label(packet, 307, app.status, Rect(x, y + 685, width, 38), 15, INK)
        if app.choosing():
            if app.left.available:
                _button(packet, self.control_id(RESTORE_LEFT), String("Left to ", color_name(app.left.rgb)),
                        "L", Rect(x + 320, y + 685, 174, 38), focus, down)
            if app.right.available:
                _button(packet, self.control_id(RESTORE_RIGHT), String("Right to ", color_name(app.right.rgb)),
                        "H", Rect(x + 502, y + 685, 174, 38), focus, down)
            _button(packet, self.control_id(KEEP), "Keep current", "M", Rect(x + 684, y + 685, 168, 38),
                    focus, down)
        return packet^
