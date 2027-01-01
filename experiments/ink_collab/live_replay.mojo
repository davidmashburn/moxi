"""Interleave two AppKit processes. Markers only schedule the test input."""

from std.ffi import external_call
from std.os import mkdir
from std.os.path import exists
from std.time import perf_counter_ns
from std.testing import assert_equal, assert_true, assert_false
from moxi.frame import FramePacket
from live import Live, SHARE, PAUSE, RECEIVE, TOO_LARGE
from live_view import LiveView
from panel import IDLE
from replica import LEFT_WING, DEFAULT_RGB
from session import NO_REQUEST
from workspace import (
    A_LEFT, A_RIGHT, A_UNDO, PAIR, PIN, PREVIEW, FIRST_PIN, CONFIRM,
    RESTORE_LEFT, KEEP, SUGGEST, TEAL, IRIS, CORAL, REFRESH,
)


def _mouse(view: LiveView, x: Float32, y: Float32, down: Bool):
    external_call["trial_pointer", NoneType](
        view.bounds.x + x, view.bounds.y + y, Int32(down)
    )


def _click(view: LiveView, x: Float32, y: Float32):
    _mouse(view, x, y, True)
    _mouse(view, x, y, False)


struct Replay:
    var full_room: Bool
    var path: String
    var step: Int
    var action: Int
    var held_request: Int
    var deadline: Int
    var artists: List[Int]
    var steps: List[Int]

    def __init__(out self, room: String, full_room: Bool = False):
        self.full_room = full_room
        self.path = room + "/step-"
        self.deadline = Int(perf_counter_ns()) + 30_000_000_000
        self.step = 0
        self.action = IDLE
        self.held_request = NO_REQUEST
        self.artists = [1, 2, 1, 2, 1, 1, 1, 2, 1, 1, 2,
                        1, 2, 1, 2, 2, 1, 2, 2, 1, 2, 2, 2]
        self.steps = [A_LEFT, A_RIGHT, SHARE, SHARE, PAIR, PIN, PREVIEW,
                      A_RIGHT, FIRST_PIN, CONFIRM, A_LEFT, RESTORE_LEFT,
                      KEEP, A_UNDO, PAUSE, A_LEFT, A_RIGHT, RECEIVE, SHARE, IDLE,
                      SUGGEST, PIN, PREVIEW]
        if full_room:
            self.artists = [1, 1, 1, 1, 1]
            self.steps = [SHARE, A_LEFT, A_LEFT, A_UNDO, SHARE]

    @no_inline
    def ready(mut self, app: Live, view: LiveView, frame: FramePacket) raises -> Bool:
        if Int(perf_counter_ns()) > self.deadline:
            raise Error(String("Timeout waiting for step ", self.step))
        while self.step < len(self.steps) and self.artists[self.step] != app.member:
            if not exists(String(self.path, self.step)):
                return False
            self.step += 1
        if self.step == len(self.steps):
            return False
        if self.full_room:
            self.action = self.steps[self.step]
            var control = view.control_id(self.action)
            assert_true(frame.semantics.node_for_id(control).enabled)
            if self.action == A_LEFT:
                _click(view, 78, 104)
            else:
                external_call["moxi_lifecycle_press", NoneType](Int32(control))
            return True
        # A marker may become visible just after the last poll. Wait for
        # that exact publication to reach the visible frame before input.
        var expected = [0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 3, 3, 3, 4, 4, 3, 4, 5, 4, 5, 5, 5]
        if app.seen() < expected[self.step]:
            return False
        assert_true(frame.semantics.is_valid())
        if self.step == 4 or self.step == 7:
            assert_equal(view.left, TEAL)
            assert_equal(view.right, IRIS)
            assert_equal(app.sent(), 1)
            assert_equal(app.seen(), 1)
            assert_equal(app.w.a.pending, NO_REQUEST)
            assert_equal(app.w.pins.revision, 0)
        elif self.step == 8:
            assert_true(app.w.a.stale())
            assert_false(app.w.preview)
            assert_false(frame.semantics.node_for_id(view.control_id(CONFIRM)).enabled)
            assert_true(frame.semantics.node_for_id(view.control_id(REFRESH)).enabled)
            assert_equal(view.left, TEAL)
            assert_equal(view.right, DEFAULT_RGB)
        elif self.step == 10 or self.step == 12:
            assert_equal(view.left, CORAL)
            assert_equal(app.w.a.pending, NO_REQUEST)
            assert_equal(app.w.pins.revision, 0)
        elif self.step == 11:
            assert_equal(view.left, IRIS)
            assert_true(app.last.available(LEFT_WING))
            assert_equal(app.last.color(LEFT_WING), CORAL)
        elif self.step == 14 or self.step == 16:
            assert_equal(view.left, IRIS)
        elif self.step == 17:
            assert_false(app.online)
            assert_equal(view.right, DEFAULT_RGB)
            assert_equal(app.seen(), 4)
        elif self.step == 19 or self.step == 20:
            assert_equal(view.left, DEFAULT_RGB)
            assert_equal(view.right, TEAL)
        self.action = self.steps[self.step]
        if self.step == 0:
            _click(view, 49, 88)  # dark eye
            _click(view, 108, 128)  # body
            _click(view, 3, 3)  # paper
            _mouse(view, 78, 104, True)
            _mouse(view, 139, 104, False)  # opposite wing
            _mouse(view, 78, 104, True)
            _mouse(view, -45, 289, False)  # matching button, different origin
        if self.step == 11:
            _mouse(view, 139, 104, False)  # held across incoming replacement
        if self.step == 14 or self.step == 15:
            # One Pause click, a redraw, then another click at exactly
            # the same point. A repeated shortcut must be harmless too.
            assert_equal(frame.semantics.node_for_id(view.control_id(PAUSE)).enabled, self.step == 14)
            assert_equal(frame.semantics.node_for_id(view.control_id(SHARE)).enabled, self.step == 15)
            _click(view, 202, -87)
            if self.step == 15:
                external_call["scratchpad_key", NoneType](Int32(ord("u")))
        if self.step == 14:
            return True
        if self.step == 0 or self.step == 1:
            external_call["scratchpad_key", NoneType](Int32(ord("q") if app.member == 1 else ord("w")))
        elif self.step == 7 or self.step == 16:
            _click(view, 139, 104)
        elif self.step == 10 or self.step == 15:
            _click(view, 78, 104)
        elif self.action != IDLE:
            var control = view.control_id(self.action)
            assert_true(frame.semantics.node_for_id(control).enabled)
            external_call["moxi_lifecycle_press", NoneType](Int32(control))
        return True

    def capture(self, var name: String):
        external_call["moxi_lifecycle_snapshot", NoneType](name.as_c_string_span().ptr(), Int32(0))

    @no_inline
    def check(mut self, app: Live, view: LiveView, handled: Int) raises:
        assert_equal(handled, Int(self.action != IDLE))
        if self.full_room:
            assert_equal(app.sent(), 1)
            assert_equal(app.online, self.step == 0)
            assert_equal(view.left, [CORAL, TEAL, DEFAULT_RGB, TEAL, TEAL][self.step])
            assert_equal(view.right, IRIS)
            if self.step == 1 or self.step == 4:
                assert_equal(app.w.status, String(TOO_LARGE))
            self.capture(String("step-", self.step, ".png"))
            self.step += 1
            return
        if self.step == 4 or self.step == 8:
            # Recalling the same coral swatch still opens a distinct review.
            assert_true(view.shown != NO_REQUEST and not app.w.a.stale())
            assert_equal(view.shown, app.w.a.pending)
            if self.step == 4:
                self.held_request = view.shown
            else:
                assert_true(self.held_request != NO_REQUEST and self.held_request != view.shown)
            external_call["color_review_probe", NoneType](Int32(self.step == 8))
        if self.step == 9:
            _mouse(view, 139, 104, True)
        if self.step == 6 or self.step == 8:
            assert_equal(view.left, CORAL)
            assert_true(app.w.preview)
            assert_equal(app.w.a.replica.color(LEFT_WING), TEAL)
            assert_equal(app.sent(), 1)
        elif self.step == 9 or self.step == 11:
            assert_equal(app.w.a.replica.color(LEFT_WING), CORAL)
        elif self.step == 13:
            assert_equal(view.left, IRIS)
        elif self.step == 15:
            assert_false(app.online)
            assert_equal(view.left, DEFAULT_RGB)
            assert_equal(app.sent(), 3)
        elif self.step == 16:
            assert_equal(app.seen(), 3)
        elif self.step == 17:
            assert_false(app.online)
            assert_equal(view.left, DEFAULT_RGB)
            assert_equal(view.right, TEAL)
            assert_equal(app.sent(), 3)
            assert_equal(app.seen(), 5)
        elif self.step == 22:
            assert_true(app.w.preview)
            assert_equal(view.left, CORAL)
            assert_equal(app.w.a.replica.color(LEFT_WING), DEFAULT_RGB)
            assert_equal(app.sent(), 4)
        print("step", self.step, "artist", app.member, "sent", app.sent(),
              "received", app.seen(), "display", view.left, view.right)
        self.capture(String("step-", self.step, ".png"))
        mkdir(String(self.path, self.step))
        self.step += 1
