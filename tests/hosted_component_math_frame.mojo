"""Hosted formula editor presentation: one layout tree per frame, font session, plot."""

from std.ffi import external_call
from std.testing import assert_true

from moxi import Rect, test_check
from moxi.event import Event, CLICK_KIND
from moxi.geometry import Point
from moxi.hosted_component import present_component_with_math
from moxi_math import close_math_font, math_font_is_open, open_math_font
from moxi_math.editor import MathCommand
from moxi_math.view import MATH_COMMAND_BASE, MATH_SOURCE, MathToolPanel
from moxi_demo.formula_catalog import FormulaHostedDemo
from moxi_demo.plot_axis_lesson import PLOT_AXIS_PLOT_CANVAS


def _flush_count() -> Int:
    return Int(external_call["moxi_host_math_test_flush_count", Int32]())


def _reset_counters():
    external_call["moxi_host_math_test_reset_counters", NoneType]()


def _present_frame(mut demo: FormulaHostedDemo, bounds: Rect, bottom: Float32) raises:
    var view = demo.build(bounds)
    _ = demo.pump_math(view)
    present_component_with_math(view, demo, bounds, bottom)


def main() raises:
    open_math_font("assets/math/STIXTwoMath-Regular.otf")
    try:
        _reset_counters()
        var demo = FormulaHostedDemo()
        var bounds = Rect(0.0, 62.0, 390.0, 720.0 - 62.0 - 34.0)
        _present_frame(demo, bounds, 34.0)
        test_check(math_font_is_open())
        test_check(_flush_count() >= 2)
        test_check(len(demo.axes.editor.layout.snapshot.glyphs) > 0)
        test_check(len(demo.scene(bounds, PLOT_AXIS_PLOT_CANVAS).commands) > 0)

        _reset_counters()
        _present_frame(demo, bounds, 34.0)
        test_check(_flush_count() >= 2)

        var view = demo.build(bounds)
        var click = Event()
        click.kind = CLICK_KIND
        click.target = MathToolPanel.INSERT.id
        var insert_bounds = view.bounds_for(MathToolPanel.INSERT.id)
        click.position = Point(insert_bounds.x + 4, insert_bounds.y + 4)
        assert_true(demo.update(click, view))
        view = demo.build(bounds)
        click.target = MATH_COMMAND_BASE + MathCommand.FRACTION.value
        var frac_bounds = view.bounds_for(click.target)
        click.position = Point(frac_bounds.x + 4, frac_bounds.y + 4)
        assert_true(demo.update(click, view))
        assert_true("frac" in demo.axes.editor.state.document.text())

        _present_frame(demo, bounds, 34.0)
        test_check(len(demo.axes.editor.layout.snapshot.glyphs) > 0)

        var peer = FormulaHostedDemo()
        _present_frame(peer, bounds, 34.0)
        test_check(len(peer.axes.editor.layout.snapshot.glyphs) > 0)

        close_math_font()
        assert_true(not math_font_is_open())
        _present_frame(demo, bounds, 34.0)
        assert_true(math_font_is_open())
        test_check(len(demo.axes.editor.layout.snapshot.glyphs) > 0)
        test_check(len(demo.scene(bounds, PLOT_AXIS_PLOT_CANVAS).commands) > 0)

        print("PASS hosted formula frame single-build presentation font+plot")
    finally:
        if math_font_is_open():
            close_math_font()