"""Two portable drawing surfaces. Only a completed gesture enters the model."""

from moxi.accessibility import AccessibilitySnapshot, Semantics, ACTION_PRESS, ROLE_BUTTON, ROLE_CANVAS
from moxi.event import (
    Event, POINTER_DOWN_KIND, POINTER_UP_KIND, DRAG_BEGIN_KIND, DRAG_UPDATE_KIND,
    DROP_KIND, WINDOW_RESIZED_KIND, FRAME_TICK_KIND, POINTER_MOVE_KIND, NONE_KIND,
)
from moxi.canvas_renderer import CanvasSceneRenderer
from moxi.raster import RasterImage
from moxi.frame import FramePacket, SurfaceMetrics
from moxi.geometry import Point, Rect
from moxi.invalidation import INVALIDATE_ALL
from moxi.palette import Color
from moxi.scene import Scene
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Mark, Studio
from duet import (
    Duet, FIRST, SECOND, SYNC, UNDO, REDO, REFLECT, ACCEPT, DISMISS,
    SIDE, TEAL, VIOLET, CORAL,
)
from panel import Panel, IDLE, _text, _label

comptime WIDTH = 920
comptime HEIGHT = 632
comptime PAPER_X = 40
comptime PAPER_Y = 132
comptime PANE_STRIDE = 440
comptime BUTTON_Y = 564
comptime PAUSE_X = 685
comptime LINK_X = 815
comptime LINK_Y = 40
comptime BRUSH_WIDTH = 8
# Two panes, two previews and a held stroke stay below 32,768 lines.
comptime VECTOR_LIMIT = 8192
comptime _DENSITY = 2
comptime _NONE = -1
comptime _INK = Color(0.11, 0.16, 0.22, 1)
comptime _MUTED = Color(0.31, 0.36, 0.42, 1)
comptime _WHITE = Color(1, 1, 1, 1)
comptime _LINE = Color(0.84, 0.86, 0.85, 1)
comptime _ACCENT = Color(0.015, 0.39, 0.39, 1)
comptime _FOCUS = Color(0.12, 0.35, 0.84, 1)
comptime _BACK = Color(0.948, 0.952, 0.938, 1)


def button_id(artist: Int, action: Int) -> Int:
    return 100 + 10 * artist + action


def _artist(artist: Int) -> String:
    return "Artist A" if artist == FIRST else "Artist B"


def _brush(artist: Int) -> UInt32:
    return UInt32(TEAL if artist == FIRST else VIOLET)


def _color(c: UInt32) -> Color:
    return Color(Float32(c >> 24) / 255, Float32((c >> 16) & 255) / 255,
                 Float32((c >> 8) & 255) / 255, 1)


@no_inline
def _control(mut packet: FramePacket, panel: Panel, artist: Int, action: Int,
             name: String, key: String, x: Float32, y: Float32, width: Float32,
             enabled: Bool, primary: Bool = False):
    var id = button_id(artist, action)
    var box = Rect(x - width/2, y - 17, width, 34)
    var title = name if action == SYNC else String(_artist(artist), " · ", name)
    var node = Semantics(id, ROLE_BUTTON, title)
    node.bounds = box
    node.hint = key
    node.enabled = enabled
    node.focused = enabled and panel.focus == id
    if enabled:
        node.set_actions(ACTION_PRESS)
    packet.semantics.append(node)
    ref scene = packet.scene
    if node.focused:
        scene.append_rounded_rect(id, Rect(box.x - 3, y - 20, width + 6, 40), _FOCUS, 10)
        scene.append_rounded_rect(id, Rect(box.x - 1, y - 18, width + 2, 36), _WHITE, 8)
    var bg = _WHITE if enabled else Color(0.90, 0.915, 0.90, 1)
    var fg = _INK if enabled else _MUTED
    if enabled and (panel.pressed == id or primary):
        bg = _INK if panel.pressed == id else _ACCENT
        fg = _WHITE
    scene.append_rounded_rect(id, box, bg, 7)
    var tint = Color(fg.red, fg.green, fg.blue, Float32(0.11 if enabled else 0.06))
    scene.append_rounded_rect(id, Rect(box.x + width - 21, y - 9, 16, 18), tint, 4)
    _text(scene, id, name, Rect(box.x + 1, box.y, width - 23, 34), 12.5, fg, 600, True)
    _text(scene, id, key, Rect(box.x + width - 21, box.y, 16, 34), 10.5, fg, 650, True)


@no_inline
def _stroke(mut scene: Scene, id: Int, paper: Rect, points: List[InkVertex], rgba: UInt32, scale: Float32 = 1):
    # All Duet samples use the same opaque round brush. The first disc
    # covers taps, subsequent discs cover the joins between line segments.
    var color = _color(rgba)
    var last = Point(0, 0)
    for i in range(len(points)):
        var sample = points[i]
        var point = Point(paper.x + scale * Float32(sample.x), paper.y + scale * Float32(sample.y))
        var w = scale * Float32(sample.width)
        if i:
            scene.append_line(id, last, point, color, w)
        scene.append_rounded_rect(id, Rect(point.x - w/2, point.y - w/2, w, w), color, w/2)
        last = point


@no_inline
def _bitmap(book: Studio) raises -> RasterImage:
    # Keep only one mark's temporary commands. Undo, Redo and merge each
    # render the actual projection, without another versioned picture.
    var edge = SIDE * _DENSITY
    var renderer = CanvasSceneRenderer(edge, edge, _WHITE)
    var page = Rect(0, 0, Float32(edge), Float32(edge))
    renderer.begin_scene()
    for i in range(len(book.marks)):
        ref mark = book.marks[i]
        var chunk = Scene()
        _stroke(chunk, i, page, mark.points, mark.color, _DENSITY)
        for command in chunk.commands:
            renderer.draw_scene_command(command)
    renderer.end_scene()
    if renderer.error_count() or renderer.fallback_count:
        raise Error("Unable to render the complete drawing")
    var image = RasterImage()
    image.width = edge
    image.height = edge
    image.pixels = renderer.rgba_bytes()
    return image^


struct DuetView:
    var input: Panel
    var dx: Float32
    var dy: Float32
    var active: Int
    var pointer: Int
    var points: List[InkVertex]
    var tickets: List[Int]
    var refresh: Bool

    def __init__(out self):
        self.input = Panel()
        self.input.focus = button_id(FIRST, SYNC)
        self.dx = 0
        self.dy = 0
        self.active = _NONE
        self.pointer = 0
        self.points = List[InkVertex]()
        self.tickets = [0, 0]
        self.refresh = False

    def _paper(self, artist: Int) -> Rect:
        return Rect(self.dx + Float32(PAPER_X + artist * PANE_STRIDE), self.dy + PAPER_Y, SIDE, SIDE)

    def _cancel(mut self):
        self.points.clear()
        self.active = _NONE
        self.input.pressed = IDLE

    @no_inline
    def _pane(self, mut packet: FramePacket, app: Duet, artist: Int) raises:
        var first = artist == FIRST
        var paper = self._paper(artist)
        var x = paper.x
        var y = paper.y
        var id = 200 + artist * 10
        var color = _color(_brush(artist))
        var pending = self.tickets[artist] > 0
        var book = app.picture(artist)
        var count = len(book.marks)
        packet.scene.append_rounded_rect(id, Rect(x, y - 31, 14, 14), color, 7)
        _label(packet, id + 1, _artist(artist), Rect(x + 23, y - 41, 114, 34), 17, _INK, 650)
        var text = String(count, " stroke" if count == 1 else " strokes")
        if pending:
            packet.scene.append_rounded_rect(id, Rect(x + 235, y - 30, 12, 12), _color(UInt32(CORAL)), 6)
            _label(packet, id + 2, "Private reflection", Rect(x + 255, y - 41, 145, 34), 15, _INK, 600)
        else:
            _label(packet, id + 2, text, Rect(x + 304, y - 41, 96, 34), 14, _MUTED, 500, True)
        var canvas = Semantics(id + 3, ROLE_CANVAS, String(_artist(artist), " · ", text))
        canvas.bounds = paper
        canvas.hint = "Drag to draw. Click to add a dot."
        packet.semantics.append(canvas)
        packet.scene.append_rect(id, Rect(x - 1, y - 1, SIDE + 2, SIDE + 4), color if self.active == artist else _LINE)
        packet.scene.append_rect(id, paper, _WHITE)
        packet.scene.push_clip(id, paper)
        var own = False
        var total = 0
        for i in range(count):
            own = own or book.marks[i].color == _brush(artist)
            total += len(book.marks[i].points)
        if total > VECTOR_LIMIT:
            packet.scene.append_bitmap(id, paper, _bitmap(book))
        else:
            for i in range(count):
                ref mark = book.marks[i]
                _stroke(packet.scene, id, paper, mark.points, mark.color)
        if pending:
            var reflection = app.preview(artist)
            _stroke(packet.scene, id, paper, reflection.points, reflection.color)
        if self.active == artist:
            _stroke(packet.scene, id, paper, self.points, _brush(artist))
        packet.scene.pop_clip(id)
        var row = self.dy + BUTTON_Y
        _control(packet, self.input, artist, UNDO, "Undo", "Z" if first else "J", x + 33, row, 62, app.can_undo(artist))
        _control(packet, self.input, artist, REDO, "Redo", "X" if first else "K", x + 101, row, 62, app.can_redo(artist))
        _control(packet, self.input, artist, REFLECT, "Reflect", "R" if first else "M", x + 181, row, 84, own and not pending)
        _control(packet, self.input, artist, ACCEPT, "Accept", "A" if first else "Y", x + 268, row, 78, pending, pending)
        _control(packet, self.input, artist, DISMISS, "Dismiss", "D" if first else "N", x + 355, row, 84, pending)

    @no_inline
    def frame(mut self, app: Duet, metrics: SurfaceMetrics) raises -> FramePacket:
        var dx = (metrics.size.width - WIDTH) / 2
        var dy = (metrics.size.height - HEIGHT) / 2
        if self.dx != dx or self.dy != dy:
            self._cancel()
        self.dx = dx
        self.dy = dy
        self.refresh = False
        for artist in [FIRST, SECOND]:
            var pending = app.ticket(artist)
            if self.tickets[artist] != pending:
                self._cancel()
                self.tickets[artist] = pending
                self.input.focus = button_id(artist, DISMISS if pending else REFLECT)
            if ((self.input.focus == button_id(artist, UNDO) and not app.can_undo(artist))
                    or (self.input.focus == button_id(artist, REDO) and not app.can_redo(artist))):
                self.input.focus = button_id(FIRST, SYNC)
        var packet = FramePacket(metrics)
        packet.invalidation.invalidate(INVALIDATE_ALL, metrics.bounds())
        packet.scene.append_rect(0, metrics.bounds(), _BACK)
        _label(packet, 10, "Ink duet", Rect(dx + PAPER_X, dy + 15, 151, 50), 28, _INK, 700)
        _label(packet, 11, "Draw on either page. Reflect mirrors your last stroke.",
               Rect(dx + 182, dy + 13, 440, 28), 15, _MUTED)
        _label(packet, 12, "Linked · edits appear on both pages" if app.linked else "Separate pages · link to combine your drawings",
               Rect(dx + 182, dy + 39, 440, 28), 14, _ACCENT if app.linked else _MUTED, 600)
        _control(packet, self.input, SECOND, SYNC, "Pause", "U", dx + PAUSE_X, dy + LINK_Y, 106, app.linked, app.linked)
        _control(packet, self.input, FIRST, SYNC, "Link pages", "L", dx + LINK_X, dy + LINK_Y, 130, not app.linked, not app.linked)
        packet.scene.append_rect(13, Rect(dx + PAPER_X, dy + 78, WIDTH - 2*PAPER_X, 1), _LINE)
        self._pane(packet, app, FIRST)
        self._pane(packet, app, SECOND)
        _label(packet, 14, app.status, Rect(dx + PAPER_X, dy + 591, WIDTH - 2*PAPER_X, 32), 14, _INK, 500, True)
        return packet^

    @no_inline
    def respond(mut self, mut app: Duet, event: Event, ax: AccessibilitySnapshot) raises -> Bool:
        var kind = event.kind
        if kind in [NONE_KIND, FRAME_TICK_KIND, POINTER_MOVE_KIND]:
            return False
        if kind == WINDOW_RESIZED_KIND:
            self._cancel()
            self.refresh = True
            return True
        if self.active != _NONE:
            if event.pointer_id != self.pointer or kind not in [
                DRAG_BEGIN_KIND, DRAG_UPDATE_KIND, DROP_KIND, POINTER_UP_KIND,
            ]:
                self._cancel()
                return True
        elif kind == POINTER_DOWN_KIND and not self.refresh:
            for artist in [FIRST, SECOND]:
                if self._paper(artist).contains(event.position):
                    self.input.pressed = IDLE
                    self.active = artist
                    self.pointer = event.pointer_id
                    break
        if self.active != _NONE:
            var artist = self.active
            var paper = self._paper(artist)
            if not paper.contains(event.position):
                self._cancel()
                return True
            var x = Float64(event.position.x - paper.x)
            var y = Float64(event.position.y - paper.y)
            var n = len(self.points)
            if not n or self.points[n-1].x != x or self.points[n-1].y != y:
                if n == 1024:
                    self._cancel()
                    app.status = "Stroke too long. Try a shorter gesture."
                    return True
                self.points.append(InkVertex(x, y, BRUSH_WIDTH))
            if kind == DROP_KIND or kind == POINTER_UP_KIND:
                var mark = Mark(self.points.copy(), _brush(artist))
                self._cancel()
                app.draw(artist, mark^)
            return True
        if self.refresh:
            return False
        if kind != POINTER_UP_KIND:
            self.input.pressed = IDLE
        var id = self.input.dispatch(event, ax)
        for artist in [FIRST, SECOND]:
            for action in [SYNC, UNDO, REDO, REFLECT, ACCEPT, DISMISS]:
                if id == button_id(artist, action):
                    self.refresh = True
                    if action == SYNC:
                        if app.linked == (artist == SECOND):
                            app.act(FIRST, SYNC, 0)
                        self.input.focus = IDLE
                    else:
                        app.act(artist, action, self.tickets[artist])
                    return True
        return True
