"""P05: bounded snapshot application; no FDG or browser geometry dependency."""
from std.sys import argv
from std.math import isfinite
from std.time import perf_counter_ns
from moxi import Rect, PlotSelection, Scene, SvgSceneRenderer
from moxi.json import json_quote
from moxi_plot import PlotDataTable, PlotSpec, PlotRuntime, PlotTheme, altair_plot_theme, plot_from_spec
from moxi_plot.plot_linear_axis import LinearAxisOrder

comptime SCHEMA_VERSION = 1
comptime MAX_ROWS = 64
comptime WIDTH = 720
comptime HEIGHT = 360


def assay_spec(theme: PlotTheme, minimum: Float32) -> PlotSpec:
    var spec = PlotSpec("Assay response by dose")
    var samples = spec.add_scatter("Samples", "x", "y", theme.mark)
    _ = spec.set_layer_size(samples, theme.marker_diameter)
    spec.add_filter_between("y", minimum, 100.0)
    _ = spec.add_click_select(painted_circles=True, clear_on_double_click=True)
    _ = spec.add_keyboard()
    return spec^


def configure_assay(mut runtime: PlotRuntime, selection: PlotSelection):
    runtime.plot.set_x_domain(0, 100)
    runtime.plot.set_y_domain(0, 100)
    runtime.plot.set_legend_visible(False)
    runtime.set_linked_selection(selection)


struct LinkedState:
    var spec: PlotSpec
    var runtime: PlotRuntime
    var theme: PlotTheme

    def __init__(out self, data: PlotDataTable, selection: PlotSelection, minimum: Float32):
        self.theme = altair_plot_theme()
        self.spec = assay_spec(self.theme, minimum)
        var bounds = Rect(0, 0, WIDTH, HEIGHT)
        self.runtime = PlotRuntime(bounds)
        self.runtime.configure(self.spec)
        self.runtime.plot = plot_from_spec(self.spec, data, bounds, self.theme)
        configure_assay(self.runtime, selection)


def symbol_styles(theme: PlotTheme) raises -> String:
    # Supply the browser with the renderer's own paths for immediate feedback.
    var scene = Scene()
    var normal = theme.marker_diameter
    var selected = theme.selection_diameter
    scene.append_rounded_rect(1, Rect(0, 0, normal, normal), theme.mark, normal / 2)
    scene.append_rounded_rect(2, Rect(0, 0, selected, selected), theme.interaction.selection, selected / 2)
    var renderer = SvgSceneRenderer(16, 16, circle_symbol_paths=True)
    renderer.render_scene(scene)
    return renderer.markup()


def main() raises:
    var args = argv()
    if len(args) < 6 or (len(args) - 4) % 2 != 0:
        raise Error("expected schema, selected key, minimum response, x/y pairs")
    var count = (len(args) - 4) // 2
    var version = Int(args[1])
    var selection = PlotSelection()
    var keys = String(args[2])
    if keys != "-1":
        for token in keys.split(","):
            var key = Int(String(token))
            if key < 0 or key >= count or not selection.add(key):
                raise Error("invalid selection key")
    var minimum = Float64(String(args[3]))
    if version != SCHEMA_VERSION or count > MAX_ROWS:
        raise Error("unsupported schema or selection/row range")
    if not isfinite(minimum) or minimum < 0 or minimum > 100:
        raise Error("minimum response must be finite and in [0,100]")
    var data = PlotDataTable()
    for i in range(count):
        var x = Float64(String(args[4 + i * 2]))
        var y = Float64(String(args[5 + i * 2]))
        if not isfinite(x) or not isfinite(y) or x < 0 or x > 100 or y < 0 or y > 100:
            raise Error("coordinates must be finite and in [0,100]")
        # The declarative filter compares Float32s. Break rounded ties
        # using the submitted response, which is also shown in the table.
        if y < minimum and Float32(y) == Float32(minimum):
            continue
        _ = data.append_with_key(i, Float32(x), Float32(y))
    var start = perf_counter_ns()
    var state = LinkedState(data, selection, Float32(minimum))
    var layout_ns = perf_counter_ns() - start
    start = perf_counter_ns()
    # Axis-wide tick/label order matches the notebook's paired SVG paint order.
    var scene = state.runtime.build_scene(closed_axis_frame=True, linear_axis_order=LinearAxisOrder.TICKS_THEN_LABELS)
    var scene_ns = perf_counter_ns() - start
    start = perf_counter_ns()
    var renderer = SvgSceneRenderer(WIDTH, HEIGHT, circle_symbol_paths=True, translate_text=True, translate_lines=True)
    renderer.render_scene(scene)
    var svg_ns = perf_counter_ns() - start
    var points = String("[")
    for i in range(state.runtime.plot.series[0].count()):
        var point = state.runtime.plot.series[0].points[i]
        var screen = state.runtime.plot.screen_point(point)
        if i > 0:
            points += ","
        points += String("{\"key\":", point.row_key, ",\"x\":", screen.x, ",\"y\":", screen.y, "}")
    points += "]"
    # The selected key and semantic node come from the actual Moxi runtime,
    # including clearing details when a filter removes the selected record.
    var selected_keys = String("[")
    for i in range(len(state.runtime.selected_hits)):
        if i:
            selected_keys += ","
        selected_keys += String(state.runtime.selected_hits[i].row_key)
    selected_keys += "]"
    var key = -1
    if state.runtime.selected.found():
        key = state.runtime.selected.row_key
    var semantics = state.runtime.accessibility()
    print(String("{\"schema\":", SCHEMA_VERSION, ",\"selected\":", key,
                 ",\"selectedKeys\":", selected_keys, ",\"symbolStyles\":", json_quote(symbol_styles(state.theme)),
                 ",\"points\":", points, ",\"sceneCommands\":", scene.count(),
                 ",\"semanticsCount\":", semantics.count(),
                 ",\"selectionSemantic\":", Int(semantics.node_for_id(20001).selected),
                 ",\"layoutNs\":", layout_ns, ",\"sceneNs\":", scene_ns,
                 ",\"svgNs\":", svg_ns, ",\"spec\":", state.spec.to_json(), "}"))
    print(renderer.markup())
