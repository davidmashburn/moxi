"""Deliver pen gestures in batches smaller than the AppKit event queue."""

from std.ffi import external_call
from std.testing import assert_equal, assert_true, assert_false
from moxi.frame import SurfaceMetrics
from moxi_vector.archive import encode_mark
from moxi_vector.studio import Mark
from moxi_vector.ink import InkVertex
from ymo.binary import bytes_equal
from duet import Duet, FIRST, SECOND, SYNC, UNDO, REDO, REFLECT, ACCEPT, DISMISS, CORAL, TEAL
from duet_sample import wing, body
from duet_view import (
    WIDTH, HEIGHT, PAPER_X, PAPER_Y, PANE_STRIDE, LINK_X, LINK_Y,
    BRUSH_WIDTH, PAUSE_X, button_id, SAVE_COPY,
)


comptime EMPTY = 0
comptime CANCEL = 1
comptime WING = 2
comptime BODY = 3
comptime LINK = 4
comptime PREVIEW = 5
comptime SPOT = 6
comptime APPLY = 7
comptime REMOVE = 8
comptime RESTORE = 9
comptime PAUSE = 10
comptime LOCAL_UNDO = 11
comptime RESUME = 12
comptime TRY_AGAIN = 13
comptime DISCARD = 14
comptime REPEAT_PAUSE = 15
comptime STAY_PAUSED = 16
comptime HOLD = 17
comptime INTERRUPT = 18
comptime DENSE = 19
comptime DENSE_PREVIEW = 20
comptime DENSE_UNDO = 21
comptime FOCUS_PAUSE = 22
comptime KEY_PAUSE = 23
comptime AFTER_PAUSE = 24
comptime FINISHED = 25


@no_inline
def _add_long_strokes(mut app: Duet) raises:
    # Once linked the two pages need 34,782 new line segments. The last
    # jump is deliberately longer than a brush diameter to expose a gap.
    for i in range(17):
        var points = List[InkVertex]()
        var y = Float64(20 + i * 22)
        for j in range(1023):
            points.append(InkVertex(16 + 240 * Float64(j) / 1022, y, BRUSH_WIDTH))
        points.append(InkVertex(312, y, BRUSH_WIDTH))
        app.draw(FIRST, Mark(points^, UInt32(TEAL)))


def _pointer(x: Float32, y: Float32, down: Bool):
    external_call["trial_pointer", NoneType](x, y, Int32(down))


def _drag(x: Float32, y: Float32):
    external_call["duet_drag", NoneType](x, y)


def _press(artist: Int, action: Int, ticket: Int = 0):
    external_call["moxi_lifecycle_press", NoneType](Int32(button_id(artist, action, ticket)))


def _key(key: Int):
    external_call["scratchpad_key", NoneType](Int32(key))


struct Rehearsal:
    var step: Int
    var cursor: Int
    var review: Int
    var saved_step: Int
    var saving: Bool

    def __init__(out self):
        self.step = EMPTY
        self.cursor = 0
        self.review = 0
        self.saved_step = -1
        self.saving = False

    @no_inline
    def drive(mut self, mut app: Duet, metrics: SurfaceMetrics) raises:
        var dx = (metrics.size.width - WIDTH) / 2
        var dy = (metrics.size.height - HEIGHT) / 2
        var x = dx + PAPER_X
        var y = dy + PAPER_Y
        # Save at the previous frame, once per checkpoint. Exercise keyboard,
        # accessibility and pointer activation on both linked and paused pages.
        if self.saved_step != self.step and self.step in [SPOT, REMOVE, RESTORE, RESUME]:
            self.saved_step = self.step
            self.saving = True
            if self.step == SPOT:
                _key(ord("s"))
            elif self.step == REMOVE:
                _press(SECOND, SAVE_COPY)
            elif self.step == RESTORE:
                _pointer(x + 350, y - 26, True)
                _pointer(x + 350, y - 26, False)
            else:
                _key(ord("f"))
            return
        if self.step == CANCEL:
            _pointer(x + 80, y + 100, True)
            _drag(x + 115, y + 90)
            _pointer(x - 8, y + 80, False)
        elif self.step == WING or self.step == BODY:
            var stroke = wing(BRUSH_WIDTH) if self.step == WING else body(BRUSH_WIDTH)
            if self.step == BODY:
                x += PANE_STRIDE
            var end = min(self.cursor + 19, len(stroke.points))
            for i in range(self.cursor, end):
                var p = stroke.points[i]
                var px = x + Float32(p.x)
                var py = y + Float32(p.y)
                if i == 0:
                    _pointer(px, py, True)
                elif i == len(stroke.points) - 1:
                    _pointer(px, py, False)
                else:
                    _drag(px, py)
            self.cursor = 0 if end == len(stroke.points) else end
        elif self.step == LINK:
            _pointer(dx + LINK_X, dy + LINK_Y, True)
            _pointer(dx + LINK_X, dy + LINK_Y, False)
        elif self.step == PREVIEW:
            _key(ord("r"))
        elif self.step == SPOT:
            _pointer(x + PANE_STRIDE + 200, y + 137, True)
            _pointer(x + PANE_STRIDE + 200, y + 137, False)
        elif self.step == APPLY:
            external_call["duet_hold_accept", NoneType](Int32(button_id(FIRST, ACCEPT, self.review)))
            _press(FIRST, ACCEPT, self.review)
        elif self.step == REMOVE:
            _key(ord("z"))
        elif self.step == RESTORE:
            _press(FIRST, REDO)
        elif self.step == PAUSE:
            _pointer(x + 100, y + 200, True)
            _drag(x + 130, y + 230)
            _key(ord("u"))
            _pointer(x + 130, y + 230, False)
        elif self.step == LOCAL_UNDO:
            _press(SECOND, UNDO)
        elif self.step == RESUME:
            _press(FIRST, SYNC)
        elif self.step == TRY_AGAIN:
            _press(SECOND, REFLECT)
        elif self.step == DISCARD:
            _press(SECOND, DISMISS, app.ticket(SECOND))
        elif self.step == REPEAT_PAUSE:
            _pointer(x + 100, y + 200, True)
            _drag(x + 130, y + 230)
            _press(SECOND, SYNC)
            _pointer(x + 130, y + 230, False)
            _key(ord("u"))
        elif self.step == STAY_PAUSED:
            _key(ord("u"))
        elif self.step == HOLD:
            _pointer(x + 150, y + 170, True)
            _drag(x + 172, y + 192)
        elif self.step == INTERRUPT:
            _key(ord("l"))
            _pointer(x + 205, y + 215, False)
        elif self.step == DENSE:
            _add_long_strokes(app)
            _key(ord("l"))
        elif self.step == DENSE_PREVIEW:
            _key(ord("r"))
        elif self.step == DENSE_UNDO:
            external_call["duet_check_retired", NoneType](
                Int32(button_id(FIRST, ACCEPT, app.ticket(FIRST)))
            )
            _key(ord("z"))
        elif self.step == FOCUS_PAUSE:
            # Set focus without activating. Lift outside the button.
            _pointer(dx + PAUSE_X, dy + LINK_Y, True)
            _pointer(dx + PAUSE_X, dy + LINK_Y + 28, False)
        elif self.step == KEY_PAUSE:
            _pointer(x + 100, y + 200, True)
            _drag(x + 130, y + 230)
            _key(32)
            _pointer(x + 130, y + 230, False)
        elif self.step == AFTER_PAUSE:
            _pointer(x + 330, y + 370, True)
            _pointer(x + 330, y + 370, False)

    @no_inline
    def check(mut self, app: Duet) raises:
        if self.saving:
            self.saving = False
            assert_true(app.status.startswith("Saved Artist "))
            assert_equal(app.ticket(FIRST), self.review if self.step == SPOT else 0)
            return
        var step = self.step
        var a = app.picture(FIRST)
        var b = app.picture(SECOND)
        if self.cursor:
            # Partial paths must stay out of both replicated drawings.
            assert_equal(len(a.marks), Int(step == BODY))
            assert_equal(len(b.marks), 0)
            return
        var counts = [0, 0, 1, 1, 2, 2, 3, 4, 3, 4, 4, 4, 3, 3, 3, 3, 3, 3, 3, 20, 20, 19, 19, 19, 20]
        assert_equal(len(a.marks), counts[step])
        var other = counts[step]
        if step == WING:
            other = 0
        if step == LOCAL_UNDO:
            other = 3
        if step == AFTER_PAUSE:
            other = 19
        assert_equal(len(b.marks), other)
        assert_equal(app.linked, (LINK <= step and step < PAUSE) or RESUME <= step < REPEAT_PAUSE
                     or DENSE <= step < KEY_PAUSE)
        if app.linked:
            for i in range(len(a.marks)):
                assert_true(bytes_equal(encode_mark(a.marks[i]), encode_mark(b.marks[i])))
        if step == PREVIEW:
            self.review = app.ticket(FIRST)
            assert_true(self.review > 0)
            assert_equal(app.preview(FIRST).color, UInt32(CORAL))
        if step == SPOT:
            assert_equal(app.ticket(FIRST), self.review)
        assert_equal(app.ticket(FIRST) > 0, step == PREVIEW or step == SPOT or step == DENSE_PREVIEW)
        assert_equal(app.ticket(SECOND) > 0, step == TRY_AGAIN)
        var reflected = 0
        for i in range(len(a.marks)):
            reflected += Int(a.marks[i].color == UInt32(CORAL))
        assert_equal(reflected, Int(step >= APPLY and step != REMOVE))
        if step == REMOVE:
            assert_true(app.can_redo(FIRST))
            assert_false(app.can_redo(SECOND))
        var name = String("step-", step, ".png")
        print(name, len(a.marks), len(b.marks), app.status)
        external_call["moxi_lifecycle_snapshot", NoneType](name.as_c_string_span().ptr(), Int32(0))
        self.step += 1
