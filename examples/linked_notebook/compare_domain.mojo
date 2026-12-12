"""Render the signed decimal fixture used by compare_altair.py."""
from std.sys import argv
from moxi import PlotSelection, Point, Rect, SvgSceneRenderer
from moxi.style import Color
from moxi_plot import PlotDataTable, PlotRuntime, PlotSpec, altair_plot_theme, plot_from_spec


def main() raises:
    var args = argv()
    if len(args) < 13 or (len(args) - 11) % 2:
        raise Error("expected x/y domain bounds, selection, palette, width, height, label size, title and x/y pairs")
    var theme = altair_plot_theme()
    if String(args[6]) == "green":
        theme.mark = Color(84 / 255, 162 / 255, 75 / 255, 0.7)
    var width = Int(String(args[7]))
    var height = Int(String(args[8]))
    var label_style = theme.label_style.value()
    label_style.size = Float32(Float64(String(args[9])))
    theme.label_style = label_style
    var spec = PlotSpec(String(args[10]))
    var samples = spec.add_scatter("Samples", "x", "y", theme.mark)
    _ = spec.set_layer_size(samples, theme.marker_diameter)
    var data = PlotDataTable()
    for i in range((len(args) - 11) // 2):
        var x = Float32(Float64(String(args[11 + 2*i])))
        var y = Float32(Float64(String(args[12 + 2*i])))
        _ = data.append_with_key(i, x, y)
    var bounds = Rect(0, 0, Float32(width), Float32(height))
    var runtime = PlotRuntime(bounds)
    runtime.configure(spec)
    runtime.plot = plot_from_spec(spec, data, bounds, theme)
    runtime.plot.set_x_domain(Float32(Float64(String(args[1]))), Float32(Float64(String(args[2]))))
    runtime.plot.set_y_domain(Float32(Float64(String(args[3]))), Float32(Float64(String(args[4]))))
    runtime.plot.set_legend_visible(False)
    var selected = String(args[5])
    var key = -1
    if selected.startswith("@"):
        var coordinates = selected[byte=1:].split(",")
        var cursor = Point(Float32(Float64(String(coordinates[0]))), Float32(Float64(String(coordinates[1]))))
        var hit = runtime.plot.hit_test(cursor, theme.marker_diameter / 2)
        if hit.found():
            key = hit.row_key
    else:
        key = Int(selected)
    var selection = PlotSelection()
    if key >= 0:
        _ = selection.add(key)
    runtime.set_linked_selection(selection, initial_fit=not selected.startswith("@"))
    var renderer = SvgSceneRenderer(width, height, circle_symbol_paths=True, translate_text=True, translate_lines=True)
    renderer.render_scene(runtime.build_scene(closed_axis_frame=True))
    print(renderer.markup())
