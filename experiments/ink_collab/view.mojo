"""Native experiment using the scratchpad's accessible controls and navigation."""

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
    REFRESH, RESTORE_LEFT, RESTORE_RIGHT, KEEP,
)

comptime WIDTH = 900
comptime HEIGHT = 690
comptime PAPER = Color(0.945, 0.948, 0.93, 1)
comptime WHITE = Color(1, 1, 1, 1)
comptime INK = Color(0.12, 0.16, 0.22, 1)
comptime MUTED = Color(0.32, 0.36, 0.42, 1)
comptime WARNING = Color(0.67, 0.21, 0.11, 1)


def config() -> WindowConfig:
    var window = WindowConfig("Moxi Ink · Shared colors", WIDTH, HEIGHT)
    window.set_min_size(WIDTH, HEIGHT)
    return window


def swatch(rgb: Int) -> Color:
    return Color(Float32(rgb >> 16) / 255, Float32((rgb >> 8) & 255) / 255,
                 Float32(rgb & 255) / 255, 1)


struct Drawing:
    var left: Int
    var right: Int
    var image: RasterImage

    def __init__(out self):
        self.left = -1
        self.right = -1
        self.image = RasterImage()

    @no_inline
    def render(mut self, mut frame: FramePacket, svg: String, editor: Editor,
               x: Float32, y: Float32, first: Bool, input: Panel) raises:
        var left = editor.replica.color(LEFT_WING)
        var right = editor.replica.color(RIGHT_WING)
        if self.left != left or self.right != right:
            self.image = moth_bitmap(project_moth(svg, left, right), 0.60)
            self.left = left
            self.right = right
        var base = 200 if first else 210
        frame.scene.append_rounded_rect(base, Rect(x, y, 416, 418), WHITE, 16)
        var rgb = TEAL if first else IRIS
        frame.scene.append_rounded_rect(base, Rect(x + 18, y + 17, 14, 14), swatch(rgb), 7)
        _label(frame, base + 1, "Artist A" if first else "Artist B",
               Rect(x + 42, y + 6, 120, 36), 17, INK, 650)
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
    var svg: String
    var input: Panel
    var first: Drawing
    var second: Drawing
    var shown: Int
    var stale: Bool
    var generation: Int

    def __init__(out self, svg: String):
        self.svg = svg
        self.input = Panel()
        self.input.focus = A_LEFT
        self.first = Drawing()
        self.second = Drawing()
        self.shown = NO_REQUEST
        self.stale = False
        self.generation = 0

    @no_inline
    def frame(mut self, app: Workspace, metrics: SurfaceMetrics) raises -> FramePacket:
        var packet = FramePacket(metrics)
        packet.invalidation.invalidate(INVALIDATE_ALL, metrics.bounds())
        packet.scene.append_rect(0, metrics.bounds(), PAPER)
        var x = (metrics.size.width - WIDTH) / 2 + 24
        var y = (metrics.size.height - HEIGHT) / 2
        var pending = app.a.pending != NO_REQUEST
        var stale = app.a.stale()
        if self.generation != app.generation:
            self.input.pressed = IDLE
            self.generation = app.generation
        if self.shown != app.a.pending or self.stale != stale:
            self.stale = stale
            self.input.pressed = IDLE
            self.shown = app.a.pending
            self.input.focus = DISCARD if pending else SUGGEST
        if (self.input.focus == RESTORE_LEFT and not app.left.available
                or self.input.focus == RESTORE_RIGHT and not app.right.available
                or self.input.focus == KEEP and not app.choosing()):
            self.input.focus = LINK
            self.input.pressed = IDLE
        var focus = self.input.focus
        var down = self.input.pressed
        _label(packet, 301, "Shared colors", Rect(x, y + 13, 300, 48), 28, INK, 700)
        _label(packet, 302, "Connected" if app.connected else "Offline",
               Rect(x + 540, y + 18, 135, 38), 15, MUTED, 600, True)
        _button(packet, LINK, "Disconnect" if app.connected else "Connect", "C",
                Rect(x + 680, y + 18, 172, 38), focus, down, True, True)
        self.first.render(packet, self.svg, app.a, x, y + 73, True, self.input)
        self.second.render(packet, self.svg, app.b, x + 436, y + 73, False, self.input)
        packet.scene.append_rounded_rect(303, Rect(x, y + 508, 852, 114), WHITE, 16)
        _label(packet, 304, "Color assistant", Rect(x + 18, y + 518, 300, 35), 18, INK, 650)
        var detail = String("Suggest a new color for A’s left wing.")
        if pending:
            packet.scene.append_rounded_rect(305, Rect(x + 18, y + 566, 24, 24),
                                             swatch(app.a.suggested), 6)
            detail = String("A’s left wing from ", color_name(app.a.observed), " to ",
                            color_name(app.a.suggested))
            if stale:
                detail += " · out of date"
        _label(packet, 306, detail, Rect(x + Float32(52 if pending else 18), y + 557, 385, 42),
               15, WARNING if stale else MUTED)
        # A second click on Refresh must never approve the replacement.
        if stale:
            _button(packet, REFRESH, "Refresh", "R", Rect(x + 440, y + 546, 130, 38),
                    focus, down, True, True)
        else:
            _button(packet, SUGGEST, "Suggest", "P", Rect(x + 440, y + 546, 130, 38),
                    focus, down, not pending, not pending)
        _button(packet, DISCARD, "Reject", "X", Rect(x + 576, y + 546, 120, 38),
                focus, down, pending)
        _button(packet, CONFIRM, "Accept", "A", Rect(x + 702, y + 546, 132, 38),
                focus, down, pending and not stale, pending and not stale)
        var width: Float32 = 320 if app.choosing() else 852
        _label(packet, 307, app.status, Rect(x, y + 631, width, 38), 15, INK)
        if app.choosing():
            if app.left.available:
                _button(packet, RESTORE_LEFT, String("Left to ", color_name(app.left.rgb)),
                        "L", Rect(x + 320, y + 631, 174, 38), focus, down)
            if app.right.available:
                _button(packet, RESTORE_RIGHT, String("Right to ", color_name(app.right.rgb)),
                        "H", Rect(x + 502, y + 631, 174, 38), focus, down)
            _button(packet, KEEP, "Keep current", "M", Rect(x + 684, y + 631, 168, 38),
                    focus, down)
        return packet^
