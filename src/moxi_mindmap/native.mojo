"""Native presenter for card and colored-branch mind maps."""
from std.ffi import external_call
from std.math import sin, cos, sqrt, pi
from moxi import Point, Rect, Size
from moxi.measure import TextMeasurement
from moxi.style import Color
from moxi.scene import Scene
from moxi.scene_text import SceneTextStyle
from moxi.macos import MacOSRenderer, MacOSCanvasSceneRenderer
from moxi_canvas.native import render_canvas
from moxi_canvas.model import SessionKind
from .topic_control import EditorField
from .application import MindMapApp, MapMode
from .model import Side, Arrangement

def measure_native_label(text: String, family: String, size: Float32, width: Float32) -> TextMeasurement:
    var content = text
    var name = family
    var lines: Int32 = 1
    var measured = external_call["moxi_window_measure_label", Float32](content.as_c_string_span().ptr(), name.as_c_string_span().ptr(), size, width, Pointer(to=lines))
    return TextMeasurement(Size(measured, size * 1.3 * Float32(lines)), Int(lines))

def branch_curve(mut scene: Scene, id: Int, src: Point, dst: Point, color: Color, width: Float32):
    var mid = (src.x + dst.x) / 2
    var last = src
    for i in range(1, 25):
        var t = Float32(i) / 24
        var u = 1 - t
        var p = Point(u*u*u*src.x + 3*u*t*mid + t*t*t*dst.x, (u*u*u+3*u*u*t)*src.y + (3*u*t*t+t*t*t)*dst.y)
        scene.append_line(id, last, p, color, width)
        last = p

def root_oval(mut scene: Scene, id: Int, box: Rect, fill: Color, border: Color, stroke: Float32):
    var rx = box.width / 2
    var ry = box.height / 2
    var cx = box.x + rx
    var cy = box.y + ry
    # Horizontal chords fill the oval through the portable Scene primitives.
    var strips = min(256, max(8, Int(box.height * 2)))
    for i in range(strips):
        var y = (Float32(i) + 0.5) / Float32(strips) * 2 - 1
        var half = rx * sqrt(max(Float32(0), 1-y*y))
        scene.append_rect(id, Rect(cx - half, box.y + Float32(i) * box.height / Float32(strips), half * 2, box.height / Float32(strips) + 0.4), fill)
    var last = Point(cx + rx, cy)
    for i in range(1, 97):
        var angle = Float32(i) * Float32(2*pi) / 96
        var p = Point(cx + rx*cos(angle), cy + ry*sin(angle))
        scene.append_line(id, last, p, border, stroke)
        last = p

def branch_scene(map: MindMapApp) raises -> Scene:
    var scene = Scene()
    ref theme = map.layout.theme
    ref camera = map.app.component.state.camera
    var zoom = Float32(camera.zoom)
    var graph = map.presented_document()
    var doc = map.doc
    if (map.mode == MapMode.MOVE or map.mode == MapMode.SPACING) and map.destination >= 0:
        doc = map.proposed
    var clip = camera.viewport
    scene.append_rect(0, clip, Color(1, 1, 1, 1))
    var stroke = theme.stroke * zoom
    var root = camera.rect(graph.world_bounds(doc.root))
    for topic in doc.topics:
        if not graph.visible(topic.id):
            continue
        var box = camera.rect(graph.world_bounds(topic.id))
        var selected = map.app.component.state.is_selected(topic.id)
        var highlight = Color(0.77, 0.87, 1, 1)
        var offset = theme.editor_offset(topic.id, doc.root, topic.text)
        var size = theme.topic_size
        if topic.id == doc.root:
            root_oval(scene, topic.id, root, theme.root_fill, Color(0.22, 0.43, 0.72, 1) if selected else theme.root_stroke, stroke)
            size = theme.root_size
        else:
            var color = theme.root_stroke
            var branch = topic.id
            while doc.topics[doc.at(branch)].parent != doc.root:
                branch = doc.topics[doc.at(branch)].parent
            if branch in theme.placements:
                color = theme.placements[branch].ink
            else:
                ref branches = doc.topics[doc.at(doc.root)].children
                for i in range(len(branches)):
                    if branches[i] == branch:
                        color = theme.branch_colors[i % len(theme.branch_colors)]
                        break
            var left = doc.arrangement != Arrangement.RIGHT_ONLY and doc.branch_side(topic.id) == Side.LEFT
            var inner = Point(box.x + (box.width if left else 0), box.y + box.height)
            var parent = camera.rect(graph.world_bounds(topic.parent))
            var start = Point(parent.x + (0 if left else parent.width), parent.y + parent.height)
            if topic.parent == doc.root:
                var cy = root.y + root.height / 2
                var offset = max(Float32(-0.55), min(Float32(0.55), (inner.y - cy)/(150*zoom)))
                start = Point(root.x + root.width/2 + Float32(-1 if left else 1)*root.width/2*sqrt(1-offset*offset), cy + root.height/2*offset)
            if selected or ((map.mode == MapMode.MOVE or map.mode == MapMode.SPACING) and map.destination == topic.id):
                scene.append_rect(topic.id, box, highlight)
            branch_curve(scene, topic.id, start, inner, color, stroke)
            var end = Point(box.x + (0 if left else box.width), inner.y)
            scene.append_line(topic.id, inner, end, color, stroke)
            if topic.folded and len(topic.children):
                var diameter = 4 * zoom
                scene.append_rounded_rect(topic.id, Rect(end.x - diameter/2, end.y - diameter/2, diameter, diameter), color, diameter/2)
        if map.mode == MapMode.EDIT and map.edit_id == topic.id:
            continue
        var text = Rect(box.x + offset.x * zoom, box.y + offset.y * zoom, max(box.width + 8*zoom, 18*zoom), max(box.height + 4*zoom, size*1.8*zoom))
        scene.append_text_styled(topic.id, topic.text, text, theme.text, SceneTextStyle(theme.family, size*zoom))
    for link in doc.links:
        if graph.visible(link.source) and graph.visible(link.target):
            var a = camera.rect(graph.world_bounds(link.source))
            var b = camera.rect(graph.world_bounds(link.target))
            branch_curve(scene, link.id, Point(a.x+a.width/2,a.y), Point(b.x+b.width/2,b.y), Color(0.4, 0.42, 0.45, 1), stroke)
    if map.app.component.state.session == SessionKind.MARQUEE:
        var a = map.app.component.state.start
        var b = map.app.component.state.last
        scene.append_rect(0, Rect(min(a.x,b.x),min(a.y,b.y),abs(b.x-a.x),abs(b.y-a.y)), Color(0.35, 0.65, 1, 0.2))
    return scene^

def render_mindmap(mut map: MindMapApp, mut paint: MacOSRenderer, mut graph: MacOSCanvasSceneRenderer) raises:
    var family = map.layout.theme.family if map.mode == MapMode.EDIT and map.layout.theme.enabled and map.edit_field == EditorField.LABEL else String()
    external_call["moxi_window_set_label_editing", NoneType](Int32(map.mode == MapMode.EDIT), family.as_c_string_span().ptr())
    if map.layout.theme.enabled:
        var scene = branch_scene(map)
        render_canvas(map.app, paint, graph, scene, map.edit_id if map.mode == MapMode.EDIT else -1)
    else:
        render_canvas(map.app, paint, graph)
