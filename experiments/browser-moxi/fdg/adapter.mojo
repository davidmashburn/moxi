"""FDG-specific input, presentation, tools and inspection."""
from std.ffi import external_call
from std.math import isfinite
from moxi import App, Rect, Point, Event, Scene, Color
from moxi.event import TEXT_INPUT_KIND, ACTION_KIND
from support import (
    BrowserState, OK, INVALID_INPUT, EXPORT_UNSUPPORTED,
    MAX_TEXT_BYTES, CAP_TEXT, CAP_WHEEL, CAP_ANIMATION, CAP_GRAPH,
)
from moxi.paint import scene_from_paint
from moxi.scene_text import SceneTextStyle
from graph_app import GraphApp, GraphTools, CANVAS, SEARCH, EXPORT, dispatch_graph_event
from layout import Layout, sample_graph, MAX_NODES, MAX_LINKS

comptime Model = GraphApp
comptime CAPABILITIES = CAP_TEXT | CAP_WHEEL | CAP_ANIMATION | CAP_GRAPH

def accepts_input(sample: Int32) -> Bool:
    if sample == 1:
        return True
    # The trusted host holds a single validated snapshot for this call.
    var nodes = Int(external_call["moxi_graph_size", Int32](Int32(0)))
    var links = Int(external_call["moxi_graph_size", Int32](Int32(1)))
    if nodes < 0 or nodes > MAX_NODES or links < 0 or links > MAX_LINKS:
        return False
    for i in range(links):
        var a = Int(external_call["moxi_graph_edge", Float64](Int32(i), Int32(0)))
        var b = Int(external_call["moxi_graph_edge", Float64](Int32(i), Int32(1)))
        var weight = external_call["moxi_graph_edge", Float64](Int32(i), Int32(2))
        if a < 0 or a >= nodes or b < 0 or b >= nodes or not isfinite(weight) or weight < 0 or weight > 1000000:
            return False
    return True

def create_app(bounds: Rect, sample: Int32) raises -> App[Model]:
    var graph = Layout()
    if sample == 1:
        graph = sample_graph()
    else:
        var nodes = Int(external_call["moxi_graph_size", Int32](Int32(0)))
        var links = Int(external_call["moxi_graph_size", Int32](Int32(1)))
        for i in range(nodes):
            # IDs are deliberately index-based in the bounded graph input ABI.
            graph.add_node(String("node-", i), Int(external_call["moxi_graph_group", Int32](Int32(i))))
        for i in range(links):
            var a = Int(external_call["moxi_graph_edge", Float64](Int32(i), Int32(0)))
            var b = Int(external_call["moxi_graph_edge", Float64](Int32(i), Int32(1)))
            var weight = external_call["moxi_graph_edge", Float64](Int32(i), Int32(2))
            graph.add_link(String("node-", a), String("node-", b), weight)
    var app = App(GraphApp(graph^), bounds)
    app.component.fit(app.view.bounds_for(CANVAS))
    return app^

def wants_animation(app: App[Model]) -> Bool:
    return not app.component.graph.paused and app.component.graph.alpha >= 0.001

def dispatch(mut state: BrowserState[Model], event: Event) -> Int32:
    if event.kind == ACTION_KIND and event.target == EXPORT:
        return EXPORT_UNSUPPORTED
    if event.kind == TEXT_INPUT_KIND and state.app.component.query.text.byte_length() + event.text.byte_length() > MAX_TEXT_BYTES:
        return INVALID_INPUT
    state.handled = dispatch_graph_event(state.app, event)
    if state.app.component.export_requested:
        state.app.component.export_requested = False
        state.app.component.message = "Browser SVG file export is outside this experimental subset"
        state.app.rebuild()
    return OK

def project(mut app: App[Model]) -> Scene:
    var controls = scene_from_paint(app.paint())
    if app.component.tools == GraphTools.SEARCH:
        var field = app.view.bounds_for(SEARCH)
        var ink = Color(0.08, 0.38, 0.35, 1)
        var bottom = field.y + field.height
        controls.append_line(SEARCH, Point(field.x, bottom), Point(field.x + field.width, bottom), ink, 1)
        if app.component.query.text == "" and app.component.query.composition == "":
            controls.append_text_styled(SEARCH, "Node ID (e.g. node-12)", field, ink, SceneTextStyle(family="system-ui", size=14))
    var graph = app.component.scene(app.view.bounds_for(CANVAS))
    for command in graph.commands:
        controls.append(command)
    return controls^
