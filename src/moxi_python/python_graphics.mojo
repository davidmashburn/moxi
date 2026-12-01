"""Decode Python drawing values and retain native plot interaction state."""

from std.collections import List
from std.ffi import external_call
from std.python import Python, PythonObject
from moxi.column_view import ColumnView
from moxi.event import (
    Event, CLICK_KIND, KEY_DOWN_KIND, POINTER_DOWN_KIND, POINTER_UP_KIND,
    POINTER_MOVE_KIND, POINTER_CANCEL_KIND, SCROLL_KIND, TOUCH_BEGIN_KIND,
    TOUCH_UPDATE_KIND, TOUCH_END_KIND, DRAG_BEGIN_KIND, DRAG_UPDATE_KIND, DROP_KIND,
)
from moxi.geometry import Point, Rect
from moxi.macos import MacOSCanvasSceneRenderer
from moxi.python_component import PythonComponent
from moxi.scene import (
    Scene, SceneCommand, SCENE_RECT, SCENE_ROUNDED_RECT, SCENE_LINE, SCENE_TEXT,
    SCENE_CLIP, SCENE_POP_CLIP,
)
from moxi.scene_text import SceneTextStyle
from moxi.style import Color
from moxi.view_node import ROOT_SCROLL_ID
from moxi_plot.plot_data import (
    PlotDataTable, COLUMN_FLOAT32, COLUMN_FLOAT64, COLUMN_INT64, COLUMN_BOOL,
    COLUMN_STRING,
)
from moxi_plot.plot_spec import PlotSpec, plot_spec_from_json
from moxi_plot.plot_view import PlotView


struct PythonGraphicKind(ImplicitlyCopyable):
    var value: Int
    comptime CANVAS = Self(9)
    comptime PLOT = Self(10)

    def __init__(out self, value: Int):
        self.value = value


def _float(source: PythonObject) raises -> Float32:
    return Float32(Float64(py=source))


def _color(source: PythonObject) raises -> Color:
    return Color(_float(source[0]), _float(source[1]), _float(source[2]), _float(source[3]))


def python_scene(source: PythonObject, origin: Rect) raises -> Scene:
    """Convert one canvas-local Python scene to window-coordinate Mojo values."""
    var builtins = Python.import_module("builtins")
    var result = Scene()
    var commands = source.commands
    for index in range(Int(py=builtins.len(commands))):
        var item = commands[index]
        var kind = Int(py=item.kind)
        if kind != SCENE_RECT and kind != SCENE_ROUNDED_RECT and kind != SCENE_LINE and kind != SCENE_TEXT:
            raise Error("Unsupported native Python drawing command")
        var rect = item.bounds
        var bounds = Rect(origin.x + _float(rect[0]), origin.y + _float(rect[1]), _float(rect[2]), _float(rect[3]))
        var command = SceneCommand(kind, index, bounds, _color(item.fill))
        command.set_stroke(_color(item.stroke), _float(item.stroke_width))
        command.set_corner_radius(_float(item.radius))
        if kind == SCENE_LINE:
            command.set_line(
                Point(origin.x + _float(item.start[0]), origin.y + _float(item.start[1])),
                Point(origin.x + _float(item.end[0]), origin.y + _float(item.end[1])),
            )
        elif kind == SCENE_TEXT:
            command.set_text(String(item.text))
            command.set_text_style(SceneTextStyle(size=_float(item.font_size)))
        result.append(command^)
    return result^


def python_plot_data(payload: PythonObject) raises -> PlotDataTable:
    """Consume the validated typed columns prepared by _native_graphics.py."""
    var builtins = Python.import_module("builtins")
    var table = PlotDataTable()
    var columns = payload[1]
    var count = Int(py=payload[2])
    for row in range(count):
        _ = table.append_with_key(row, 0, 0, False, False)
    for index in range(Int(py=builtins.len(columns))):
        var column = columns[index]
        var name = String(column[0])
        var kind = Int(py=column[1])
        if name != "x" and name != "y":
            if not table.add_column(name, kind):
                raise Error("Invalid native plot column")
        var cells = column[2]
        for row in range(count):
            var cell = cells[row]
            var valid = Bool(cell[0])
            if kind == COLUMN_FLOAT32:
                _ = table.set_float_field(name, row, _float(cell[1]), valid)
            elif kind == COLUMN_FLOAT64:
                _ = table.set_float64_field(name, row, Float64(py=cell[1]), valid)
            elif kind == COLUMN_INT64:
                _ = table.set_int_field(name, row, Int64(Int(py=cell[1])), valid)
            elif kind == COLUMN_BOOL:
                _ = table.set_bool_field(name, row, Bool(cell[1]), valid)
            elif kind == COLUMN_STRING:
                _ = table.set_string_field(name, row, String(cell[1]), valid)
            else:
                raise Error("Unsupported native plot column kind")
    return table^


struct PythonGraphicNode:
    var id: Int
    var kind: PythonGraphicKind
    var active: Bool
    var bounds: Rect
    var clip: Rect
    var source_index: Int
    var scene: Scene
    var plot: PlotView
    var signature: String
    var error: String

    def __init__(out self, id: Int, kind: PythonGraphicKind, bounds: Rect):
        self.id = id
        self.kind = kind
        self.active = True
        self.bounds = bounds
        self.clip = bounds
        self.source_index = -1
        self.scene = Scene()
        self.plot = PlotView(PlotSpec(), PlotDataTable(), bounds)
        self.signature = ""
        self.error = ""


struct PythonGraphics:
    """Native plot state belongs to stable node IDs, independent of Python rebuilds."""

    var nodes: List[PythonGraphicNode]
    var source: PythonObject
    var source_generation: Int
    var custom_scene_active: Bool
    var capture_id: Int
    var focus_id: Int
    var api: PythonObject
    var builtins: PythonObject

    def __init__(out self) raises:
        self.nodes = List[PythonGraphicNode]()
        self.api = Python.import_module("moxi._native_graphics")
        self.builtins = Python.import_module("builtins")
        self.source = self.builtins.getattr(self.builtins, "None")
        self.source_generation = -1
        self.custom_scene_active = False
        self.capture_id = -1
        self.focus_id = -1

    def _index(self, id: Int) -> Int:
        for index in range(len(self.nodes)):
            if self.nodes[index].id == id:
                return index
        return -1

    def sync(mut self, component: PythonComponent, view: ColumnView) raises:
        var source = component.cached_view[0]
        var generation = Int(py=component.cached_view[1])
        if generation == self.source_generation:
            for index in range(len(self.nodes)):
                if self.nodes[index].active:
                    var bounds = view.bounds_for(self.nodes[index].id)
                    var previous = self.nodes[index].bounds
                    self.nodes[index].bounds = bounds
                    self.nodes[index].clip = _node_clip(view, self.nodes[index].id)
                    if self.nodes[index].kind.value == PythonGraphicKind.PLOT.value:
                        self.nodes[index].plot.set_bounds(bounds)
                    elif previous.x != bounds.x or previous.y != bounds.y:
                        var item = source.nodes[self.nodes[index].source_index]
                        self.nodes[index].scene = python_scene(item.scene, bounds)
            return
        self.source = source
        self.source_generation = generation
        for index in range(len(self.nodes)):
            self.nodes[index].active = False
        if not Bool(self.builtins.isinstance(source, component.api.ColumnView)):
            self.nodes.clear()
            self.capture_id = -1
            self.focus_id = -1
            return
        var nodes = source.nodes
        for position in range(Int(py=self.builtins.len(nodes))):
            var item = nodes[position]
            var kind = PythonGraphicKind(Int(py=item.kind))
            if kind.value != PythonGraphicKind.CANVAS.value and kind.value != PythonGraphicKind.PLOT.value:
                continue
            var id = Int(py=item.id)
            var bounds = view.bounds_for(id)
            var index = self._index(id)
            if index < 0:
                self.nodes.append(PythonGraphicNode(id, kind, bounds))
                index = len(self.nodes) - 1
            ref node = self.nodes[index]
            var previous_kind = node.kind
            node.active = True
            node.kind = kind
            node.bounds = bounds
            node.clip = _node_clip(view, id)
            node.source_index = position
            node.error = ""
            try:
                if kind.value == PythonGraphicKind.CANVAS.value:
                    node.scene = python_scene(item.scene, bounds)
                else:
                    var payload = self.api.plot_payload(item)
                    var signature = String(payload[3])
                    if signature != node.signature or previous_kind.value != kind.value:
                        var spec = plot_spec_from_json(String(payload[0]))
                        var data = python_plot_data(payload)
                        if not spec.validate_data(data):
                            raise Error("Plot specification references unavailable or incompatible data fields")
                        node.plot.replace_spec(spec, data)
                        node.signature = signature
                    node.plot.set_bounds(bounds)
            except err:
                node.error = String("Graphics error: ", err)
        var index = len(self.nodes) - 1
        while index >= 0:
            if not self.nodes[index].active:
                if self.capture_id == self.nodes[index].id:
                    self.capture_id = -1
                if self.focus_id == self.nodes[index].id:
                    self.focus_id = -1
                _ = self.nodes.pop(index)
            index -= 1

    def dispatch(mut self, event: Event, view: ColumnView, native_focus: Int = -1) -> Bool:
        var pointer = (
            event.kind == POINTER_DOWN_KIND or event.kind == POINTER_UP_KIND
            or event.kind == POINTER_MOVE_KIND or event.kind == POINTER_CANCEL_KIND
            or event.kind == CLICK_KIND or event.kind == SCROLL_KIND
            or event.kind == TOUCH_BEGIN_KIND or event.kind == TOUCH_UPDATE_KIND
            or event.kind == TOUCH_END_KIND or event.kind == DRAG_BEGIN_KIND
            or event.kind == DRAG_UPDATE_KIND or event.kind == DROP_KIND
        )
        if not pointer and event.kind != KEY_DOWN_KIND:
            return False
        var target: Int
        if event.kind == KEY_DOWN_KIND:
            target = native_focus if native_focus >= 0 else self.focus_id
        elif self.capture_id >= 0 and event.kind != SCROLL_KIND:
            target = self.capture_id
        else:
            target = view.hit_test(event.position)
        var routed = event
        if event.kind == POINTER_UP_KIND and self.capture_id >= 0 and view.hit_test(event.position) == target:
            # Native mouse streams contain down/up. App synthesizes CLICK for
            # its own component dispatch, so mirror that activation for plots.
            routed.kind = CLICK_KIND
        if event.kind == POINTER_DOWN_KIND or event.kind == TOUCH_BEGIN_KIND:
            self.capture_id = target
            self.focus_id = target
        var changed = False
        for index in range(len(self.nodes)):
            ref node = self.nodes[index]
            if not node.active or node.kind.value != PythonGraphicKind.PLOT.value or node.error:
                continue
            if node.id == target:
                changed = node.plot.dispatch(routed) or changed
            elif event.kind == POINTER_MOVE_KIND and node.plot.runtime.hovered.found():
                node.plot.clear_hover()
                changed = True
        if event.kind == POINTER_UP_KIND or event.kind == POINTER_CANCEL_KIND or event.kind == TOUCH_END_KIND or event.kind == DROP_KIND:
            self.capture_id = -1
        return changed

    def scene_for(mut self, index: Int) -> Scene:
        ref node = self.nodes[index]
        if node.error:
            return _error_scene(node.id, node.bounds, node.error)
        if node.kind.value == PythonGraphicKind.PLOT.value:
            var scene = node.plot.build_scene()
            for command in scene.commands:
                if (command.kind != SCENE_RECT and command.kind != SCENE_ROUNDED_RECT
                    and command.kind != SCENE_LINE and command.kind != SCENE_TEXT
                    and command.kind != SCENE_CLIP and command.kind != SCENE_POP_CLIP):
                    return _error_scene(node.id, node.bounds, "This plot style needs a path-capable renderer")
            return scene^
        var result = Scene()
        result.commands = node.scene.commands.copy()
        return result^

    def render(mut self, mut renderer: MacOSCanvasSceneRenderer) raises:
        # Replace native custom commands once for the complete frame,
        # including multiple independent graphics nodes and local clips.
        if len(self.nodes) == 0 and not self.custom_scene_active:
            return
        external_call["moxi_window_begin_scoped_custom_paint", NoneType]()
        self.custom_scene_active = len(self.nodes) > 0
        for index in range(len(self.nodes)):
            if not self.nodes[index].active:
                continue
            var bounds = self.nodes[index].clip
            if bounds.width <= 0 or bounds.height <= 0:
                continue
            var clips = List[Rect]()
            clips.append(bounds)
            _native_clip(bounds)
            var scene = self.scene_for(index)
            for command in scene.commands:
                if command.kind == SCENE_CLIP:
                    clips.append(clips[len(clips) - 1].intersection(command.bounds))
                    _native_clip(clips[len(clips) - 1])
                elif command.kind == SCENE_POP_CLIP:
                    if len(clips) > 1:
                        _ = clips.pop()
                    _native_clip(clips[len(clips) - 1])
                elif clips[len(clips) - 1].width > 0 and clips[len(clips) - 1].height > 0:
                    renderer.draw_scene_command(command)
                    external_call["moxi_window_seal_custom_paint", NoneType]()
        renderer.end_scene()


def _error_scene(id: Int, bounds: Rect, message: String) -> Scene:
    var scene = Scene()
    scene.append(SceneCommand(SCENE_RECT, id, bounds, Color(0.20, 0.08, 0.10, 1)))
    var inset = Rect(bounds.x + 12, bounds.y + 10, max(Float32(0), bounds.width - 24), max(Float32(0), bounds.height - 20))
    scene.append_text(id, message, inset, Color(1, 0.72, 0.72, 1))
    return scene^


def _native_clip(bounds: Rect) raises:
    external_call["moxi_window_set_custom_clip", NoneType](bounds.x, bounds.y, bounds.width, bounds.height)


def _node_clip(view: ColumnView, id: Int) -> Rect:
    var result = view.bounds_for(id)
    if view.clip_to_bounds or view.scroll_max_offset(ROOT_SCROLL_ID) > 0:
        result = result.intersection(view.layout_spec.bounds)
    var parent = -1
    for node in view.children:
        if node.id == id:
            parent = node.parent_id
            break
    var hops = 0
    while parent != -1 and hops < view.child_count():
        var found = False
        for node in view.children:
            if node.id == parent:
                if node.clip_children or view.scroll_max_offset(node.id) > 0:
                    result = result.intersection(node.bounds)
                parent = node.parent_id
                found = True
                break
        if not found:
            return Rect(0, 0, 0, 0)
        hops += 1
    return result
