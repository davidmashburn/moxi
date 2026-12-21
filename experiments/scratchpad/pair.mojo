"""Probe two concurrent AppKit processes, each with its own live view."""

from std.ffi import external_call
from std.os.path import exists
from std.testing import assert_equal, assert_true
from std.time import perf_counter_ns
from moxi.backend import BACKEND_MACOS_APPKIT
from moxi.event import NONE_KIND
from moxi.frame import FramePacket, submit_frame
from moxi.macos import MacOSWindow
from moxi.native_frame import NativeFrameRenderer
from model import Scratchpad, STALE, APPLIED
from panel import (
    Panel, IDLE, PROPOSE, ACCEPT, SET_SEVEN, RESET, REOPEN,
    METRIC_BASE, DIAGNOSTIC, SAVE_STATUS,
)


def _press(
    action: Int, mut app: Scratchpad, mut window: MacOSWindow,
    mut renderer: NativeFrameRenderer[BACKEND_MACOS_APPKIT], mut panel: Panel,
    mut frame: FramePacket,
) raises:
    external_call["moxi_lifecycle_press", NoneType](Int32(action))
    window.pump()
    var event = window.poll_event()
    var count = 0
    while event.kind != NONE_KIND:
        var intent = panel.dispatch(event, frame.semantics)
        if intent != IDLE:
            assert_equal(intent, action)
            app.dispatch_visible(intent, frame.semantics)
            count += 1
        event = window.poll_event()
    assert_equal(count, 1)
    frame = panel.frame(app.state(), window.metrics())
    submit_frame(window, renderer, frame)


def exercise_pair(
    author: Bool, mut app: Scratchpad, mut window: MacOSWindow,
    mut renderer: NativeFrameRenderer[BACKEND_MACOS_APPKIT], mut panel: Panel,
    mut frame: FramePacket,
) raises:
    # The ready marker orders just the first edit. Later synchronization
    # depends entirely on observing committed revisions in the shared file.
    var ready = app.path + ".ready"
    var start = Int(perf_counter_ns())
    assert_equal(app.revision, 1)
    if author:
        _press(PROPOSE, app, window, renderer, panel, frame)
        assert_true(app.pending)
        with open(ready, "w") as dest:
            dest.write("pending")
    else:
        while not exists(ready):
            if Int(perf_counter_ns()) - start > 15_000_000_000:
                raise Error("waiting for proposal timed out")
            window.wait_for_work(0.05)
            window.pump()
        _press(SET_SEVEN, app, window, renderer, panel, frame)
        assert_equal(app.revision, 2)
    while window.is_open():
        if Int(perf_counter_ns()) - start > 15_000_000_000:
            raise Error("waiting for other window timed out")
        window.wait_for_work(0.1)
        window.pump()
        if not app.follow_once():
            continue
        frame = panel.frame(app.state(), window.metrics())
        submit_frame(window, renderer, frame)
        assert_true(frame.semantics.is_valid())
        if author and app.revision == 2:
            assert_true(not app.pending)
            assert_equal(frame.semantics.node_for_id(DIAGNOSTIC).label, STALE)
            assert_equal(frame.semantics.node_for_id(METRIC_BASE + 2).label, "19")
            _press(PROPOSE, app, window, renderer, panel, frame)
            _press(ACCEPT, app, window, renderer, panel, frame)
            assert_equal(app.diagnostic, APPLIED)
            assert_equal(app.revision, 3)
            assert_equal(frame.semantics.node_for_id(METRIC_BASE + 4).label, "95")
        elif not author:
            assert_equal(app.revision, 3)
            assert_equal(frame.semantics.node_for_id(METRIC_BASE + 4).label, "95")
            var name = String("paired.png")
            external_call["moxi_lifecycle_snapshot", NoneType](
                name.as_c_string_span().ptr(), Int32(0)
            )
            _press(RESET, app, window, renderer, panel, frame)
            assert_equal(app.revision, 4)
            print("PASS second window observed approval and reset the workspace")
            return
        else:
            assert_equal(app.revision, 4)
            assert_equal(app.extra, "")
            assert_equal(frame.semantics.node_for_id(METRIC_BASE + 2).label, "11")
            # Simulate an unavailable path without touching the peer's file.
            var original = app.path
            app.path = original + ".missing"
            assert_true(app.follow_once())
            frame = panel.frame(app.state(), window.metrics())
            submit_frame(window, renderer, frame)
            assert_equal(frame.semantics.node_for_id(SAVE_STATUS).label, "Offline")
            assert_true(not frame.semantics.node_for_id(RESET).enabled)
            var name = String("offline.png")
            external_call["moxi_lifecycle_snapshot", NoneType](
                name.as_c_string_span().ptr(), Int32(0)
            )
            app.path = original
            _press(REOPEN, app, window, renderer, panel, frame)
            assert_equal(frame.semantics.node_for_id(SAVE_STATUS).label, "Saved")
            assert_equal(app.revision, 4)
            print("PASS first window invalidated review and recovered after reset and outage")
            return
    raise Error("window closed during paired probe")
