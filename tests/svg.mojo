"""SVG Web-target serialization contract test."""

from moxi import (
    Color,
    Rect,
    Scene,
    SvgSceneRenderer,
    test_check,
)
from moxi_plot import Plot
from moxi_demo.plot_fixtures import make_plot_scenario


def test_clip_ids() raises:
    var scene = Scene()
    var bounds = Rect(0.0, 0.0, 100.0, 80.0)
    # Repeated command IDs and depths must not alias emitted SVG definitions.
    scene.push_clip(7, bounds)
    scene.push_clip(7, bounds)
    scene.pop_clip()
    scene.push_clip(7, bounds)
    scene.pop_clip()
    scene.pop_clip()
    scene.push_clip(7, bounds)
    scene.pop_clip()
    var renderer = SvgSceneRenderer(100, 80)
    for frame in range(2):
        renderer.render_scene(scene)
        test_check(renderer.clip_depth == 0)
        test_check(renderer.frame_count == frame + 1)
        for id in range(1, 5):
            test_check(String("id=\"moxi-clip-", id, "\"") in renderer.markup())
            test_check(String("clip-path=\"url(#moxi-clip-", id, ")\"") in renderer.markup())
        test_check("moxi-clip-5" not in renderer.markup())


def test_text_spacing() raises:
    var labels = ["A B", "A   B", " C", "D ", "  ", "A  <&>", "α  β"]
    for i in range(len(labels)):
        var scene = Scene()
        scene.append_text(1, labels[i], Rect(4, 2, 80, 12), Color(0, 0, 0, 1))
        var renderer = SvgSceneRenderer(100, 20, translate_text=i % 2 == 0)
        renderer.render_scene(scene)
        var markup = renderer.markup()
        test_check(("xml:space=\"preserve\"" in markup) == (i != 0))
        var escaped = "A  &lt;&amp;&gt;" if i == 5 else labels[i]
        test_check(String(">", escaped, "</text>") in markup)


def main() raises:
    test_clip_ids()
    test_text_spacing()
    var symbols = Scene()
    symbols.append_rounded_rect(1, Rect(2, 4, 6, 6), Color(1, 0, 0, 0.5), 3)
    symbols.append_rounded_rect(2, Rect(12, 4, 8, 6), Color(1, 0, 0, 1), 3)
    symbols.append_text(3, "Label", Rect(4, 2, 12, 8), Color(0, 0, 0, 1))
    var symbol_renderer = SvgSceneRenderer(24, 16, circle_symbol_paths=True, translate_text=True)
    symbol_renderer.render_scene(symbols)
    test_check("<text transform=\"translate(4.0,10.0)\"" in symbol_renderer.markup())
    test_check("M3.0,0A3.0,3.0,0,1,1,-3.0,0" in symbol_renderer.markup())
    test_check("opacity=\"0.5\"" in symbol_renderer.markup())
    test_check("<rect x=\"12.0\"" in symbol_renderer.markup())
    var plot = make_plot_scenario(Rect(0.0, 0.0, 320.0, 240.0))
    var renderer = SvgSceneRenderer(320, 240)
    renderer.render_scene(plot.build_scene())
    test_check(renderer.frame_count == 1)
    test_check(renderer.markup().count_codepoints() > 100)
    test_check(renderer.markup().startswith("<svg"))
    test_check(renderer.markup().endswith("</svg>"))
    var escaped = Plot(Rect(0.0, 0.0, 100.0, 80.0))
    escaped.set_title("A <plot> & more")
    renderer.render_scene(escaped.build_scene())
    test_check(renderer.markup().count_codepoints() > 100)
    print("Moxi SVG test passed")
