"""Optional embedded-Python implementation of the native Component trait."""

from std.python import Python, PythonObject
from .component import Component
from .column_view import ColumnView
from .geometry import Rect
from .event import Event
from .tasks import RequestScheduler


struct PythonComponent(Component):
    var api: PythonObject
    var component: PythonObject
    var builtins: PythonObject
    var cached_view: PythonObject
    var history_api: PythonObject
    var history_enabled: Bool

    def __init__(out self, component: PythonObject) raises:
        self.api = Python.import_module("moxi.component")
        self.builtins = Python.import_module("builtins")
        if not Bool(self.builtins.isinstance(component, self.api.Component)):
            raise Error("create_component() must return a moxi.component.Component")
        self.component = component
        self.history_api = Python.import_module("moxi.history")
        self.history_enabled = (
            Bool(self.builtins.hasattr(self.history_api, "_history_state"))
            and Int(py=self.history_api._history_state(component)) >= 0
        )
        # A Python cell lets immutable Component.build publish its exact source
        # for the graphics host without calling the author's build twice.
        self.cached_view = self.builtins.list()
        self.cached_view.append(self.builtins.getattr(self.builtins, "None"))
        self.cached_view.append(0)

    def history_state(self) raises -> Int:
        """Read the Python command availability mask only for opted-in instances."""
        if not self.history_enabled:
            return -1
        return Int(py=self.history_api._history_state(self.component))

    def _rect(self, bounds: Rect) raises -> PythonObject:
        return self.api.Rect(bounds.x, bounds.y, bounds.width, bounds.height)

    def _event(self, e: Event) raises -> PythonObject:
        return self.api.Event(
            self.api.EventKind(e.kind), e.target, e.action_id,
            self.api.Point(e.position.x, e.position.y), e.key, e.modifiers,
            e.key_repeat, e.text, e.selection_start, e.selection_end,
            e.replacement_start, e.replacement_end, self.api.Size(e.size.width, e.size.height),
            e.delta_seconds, self.api.Point(e.scroll_delta.x, e.scroll_delta.y),
            e.task_id, e.task_status, e.request_key, e.request_generation, e.request_scope_id,
            e.pointer_id, e.buttons, self.api.Point(e.drag_delta.x, e.drag_delta.y), e.focused, e.is_activation(),
        )

    def _layout(self, view: ColumnView) raises -> PythonObject:
        var bounds = self.builtins.dict()
        for node in view.children:
            bounds[node.id] = self._rect(node.bounds)
        return self.api.Layout(bounds)

    def _build(self, bounds: Rect, localized: Bool) -> ColumnView:
        try:
            var rect = self._rect(bounds)
            var source = self.component.localized_view(rect) if localized else self.component.build(rect)
            var view = ColumnView(bounds, Float32(Float64(py=source.padding)), Float32(Float64(py=source.spacing)))
            var nodes = source.nodes
            var kinds = self.api.NodeKind
            for index in range(Int(py=self.builtins.len(nodes))):
                var node = nodes[index]
                var kind = Int(py=node.kind)
                var parent = Int(py=node.parent)
                var id = Int(py=node.id)
                var h = Float32(Float64(py=node.height))
                var title = String(node.text)
                if kind == Int(py=kinds.LABEL):
                    view.add_label_to(parent, id, title, h)
                elif kind == Int(py=kinds.BUTTON):
                    view.add_button_to(parent, id, title, h)
                elif kind == Int(py=kinds.COLUMN):
                    _ = view.add_column_to(parent, id, h, Float32(Float64(py=node.padding)), Float32(Float64(py=node.spacing)))
                elif kind == Int(py=kinds.ROW):
                    _ = view.add_row_to(parent, id, Float32(Float64(py=node.width)), h, Float32(Float64(py=node.padding)), Float32(Float64(py=node.spacing)))
                elif kind == Int(py=kinds.TEXT_INPUT):
                    view.add_text_input_to(parent, id, title, h)
                elif kind == Int(py=kinds.CHECKBOX):
                    view.add_checkbox_to(parent, id, title, Bool(node.value), h)
                elif kind == Int(py=kinds.PROGRESS):
                    view.add_progress_to(parent, id, title, Float32(Float64(py=node.value)), h)
                elif kind == Int(py=kinds.SLIDER):
                    view.add_slider_to(parent, id, title, Float32(Float64(py=node.value)), h)
                elif kind == Int(py=kinds.CANVAS) or kind == Int(py=kinds.PLOT):
                    view.add_canvas_to(parent, id, title, h)
                else:
                    raise Error("Unsupported Python node kind")
                if not Bool(self.builtins.getattr(node, "enabled", True)):
                    view.set_enabled(id, False)
                var width = Float32(Float64(py=node.width))
                if width > 0:
                    view.set_preferred_width(id, width)
                var label = String(node.accessibility_label)
                if label:
                    view.set_accessibility_label(id, label)
            view.layout()
            self.cached_view.__setitem__(0, value=source)
            self.cached_view.__setitem__(1, value=self.cached_view[1].__add__(1))
            return view^
        except err:
            try:
                self.cached_view.__setitem__(0, value=self.builtins.getattr(self.builtins, "None"))
                self.cached_view.__setitem__(1, value=self.cached_view[1].__add__(1))
            except:
                pass
            print("Python component build failed:", err)
            var view = ColumnView(bounds, 12, 8)
            view.add_label(0, String("Python component error: ", err), 48)
            view.layout()
            return view^

    def build(self, bounds: Rect) -> ColumnView:
        return self._build(bounds, False)

    def localized_view(mut self, bounds: Rect) -> ColumnView:
        return self._build(bounds, True)

    def reconcile_requests(mut self, mut requests: RequestScheduler):
        try:
            var batch = self.api.Requests()
            self.component.reconcile_requests(batch)
            var changes = batch._changes
            for i in range(Int(py=self.builtins.len(changes))):
                var item = changes[i]
                if Bool(item[0]):
                    _ = requests.request(Int(py=item[1]), String(item[2]), Float32(Float64(py=item[3])), String(item[4]))
                else:
                    _ = requests.cancel_key(Int(py=item[1]))
        except err:
            print("Python component reconcile_requests failed:", err)

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        try:
            var hook = self.component.update
            if Bool(self.api._is_default_event_hook(hook, "update")):
                return False
            return Bool(hook(self._event(event), self._layout(view)))
        except err:
            print("Python component update failed:", err)
            return False

    def update_retained(mut self, event: Event, view: ColumnView) -> Bool:
        try:
            var hook = self.component.update_retained
            if Bool(self.api._is_default_event_hook(hook, "update_retained")):
                return False
            return Bool(hook(self._event(event), self._layout(view)))
        except err:
            print("Python component update_retained failed:", err)
            return False

    def localized_dispatch(mut self, event: Event, view: ColumnView) -> Int:
        try:
            return Int(py=self.component.localized_dispatch(self._event(event), self._layout(view)))
        except err:
            print("Python component localized_dispatch failed:", err)
            return 0

    def localized_last_child_nodes(self) -> Int:
        try:
            return Int(py=self.component.localized_last_child_nodes())
        except err:
            print("Python component localized_last_child_nodes failed:", err)
            return 0

    def localized_last_child_commands(self) -> Int:
        try:
            return Int(py=self.component.localized_last_child_commands())
        except err:
            print("Python component localized_last_child_commands failed:", err)
            return 0

    def supports_localized_execution(self) -> Bool:
        try:
            return Bool(self.component.supports_localized_execution())
        except err:
            print("Python component supports_localized_execution failed:", err)
            return False

    def scroll_reset_target(self, event: Event) -> Int:
        try:
            var hook = self.component.scroll_reset_target
            if Bool(self.api._is_default_event_hook(hook, "scroll_reset_target")):
                return -1
            return Int(py=hook(self._event(event)))
        except err:
            print("Python component scroll_reset_target failed:", err)
            return -1

    def intercepts_pointer(self, event: Event) -> Bool:
        try:
            var hook = self.component.intercepts_pointer
            if Bool(self.api._is_default_event_hook(hook, "intercepts_pointer")):
                return False
            return Bool(hook(self._event(event)))
        except err:
            print("Python component intercepts_pointer failed:", err)
            return False

    def clipboard_copy(mut self, target: Int, view: ColumnView) -> String:
        try:
            return String(self.component.clipboard_copy(target, self._layout(view)))
        except err:
            print("Python component clipboard_copy failed:", err)
            return ""

    def clipboard_cut(mut self, target: Int, view: ColumnView) -> String:
        try:
            return String(self.component.clipboard_cut(target, self._layout(view)))
        except err:
            print("Python component clipboard_cut failed:", err)
            return ""

    def clipboard_paste(mut self, target: Int, text: String, view: ColumnView) -> Bool:
        try:
            return Bool(self.component.clipboard_paste(target, text, self._layout(view)))
        except err:
            print("Python component clipboard_paste failed:", err)
            return False
