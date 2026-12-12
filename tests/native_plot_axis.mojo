"""Run against the AppKit host so accidentally selecting the SVG fallback fails."""
from moxi.scene_text import SceneTextStyle
from moxi.testing import test_check
from moxi.geometry import Rect
from moxi_plot import Plot, altair_plot_theme
from moxi_plot.axis_text import measure_axis_line
from plotting import check_proportional_axes


def main() raises:
    var mono = SceneTextStyle("monospace", 14)
    var wide = measure_axis_line("WWW", mono)
    var thin = measure_axis_line("iii", mono)
    test_check(abs(wide.advance - thin.advance) < 0.001)
    var fallback = SceneTextStyle("Missing Moxi Fixture Family", 14, fallback="monospace")
    test_check(measure_axis_line("iii", fallback).advance == thin.advance)
    var sans = SceneTextStyle("sans-serif", 14)
    test_check(measure_axis_line("g", sans).below > measure_axis_line("W", sans).below)
    var theme = altair_plot_theme()
    var plot = Plot(Rect(0, 0, 400, 238), theme)
    plot.set_title("W")
    var initial_top = plot.plot_area.y
    plot.set_title("Ǻ")
    test_check(plot.plot_area.y > initial_top)
    var accented = measure_axis_line(plot.title, theme.title_style.value())
    var found = False
    for c in plot.build_scene().commands:
        if c.id == 400:
            found = True
            test_check(c.bounds.y + c.bounds.height >= 5 + accented.above)
    test_check(found)
    plot.set_title("W")
    test_check(plot.plot_area.y == initial_top)
    check_proportional_axes()
    print("Native plot axis measurements and resize regressions passed")
