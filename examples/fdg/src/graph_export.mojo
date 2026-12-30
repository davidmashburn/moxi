"""FDG exports the existing Scene through Moxi's SVG backend in every format."""
from moxi.svg_export import write_svg
from moxi import Rect, Scene, SvgSceneRenderer
from moxi.scene import SCENE_RECT, SCENE_ROUNDED_RECT, SCENE_LINE, SCENE_TEXT, SCENE_CLIP, SCENE_POP_CLIP
from graph_app import GraphApp

struct ExportFormat:
    var value: String

    def __init__(out self, path: String) raises:
        if path.endswith(".svg"):
            self.value = "svg"
        elif path.endswith(".png"):
            self.value = "png"
        elif path.endswith(".pdf"):
            self.value = "pdf"
        else:
            raise Error("Unsupported export format: use .svg, .png or .pdf")

def scene_svg(scene: Scene, bounds: Rect) raises -> String:
    # Explicit FDG subset: reject newly introduced primitives until their SVG
    # fidelity is verified. Shared SVG image/gradient fallbacks are not exports.
    for i in range(scene.count()):
        var kind = scene.command(i).kind
        if kind != SCENE_RECT and kind != SCENE_ROUNDED_RECT and kind != SCENE_LINE and kind != SCENE_TEXT and kind != SCENE_CLIP and kind != SCENE_POP_CLIP:
            raise Error(String("Unsupported FDG export scene command: ", kind))
    var renderer = SvgSceneRenderer(Int(bounds.width), Int(bounds.height))
    renderer.render_scene(scene)
    return renderer.markup()

def export_graph(state: GraphApp, bounds: Rect, var path: String) raises:
    var format = ExportFormat(path)
    # Change origin only: preserve viewport scale/pan, selection, labels,
    # neighborhood filtering and the current simulation positions.
    var local = Rect(0, 0, bounds.width, bounds.height)
    var svg = scene_svg(state.scene(local), local)
    write_svg(svg^, path, format.value)
    print("Exported ", path)
