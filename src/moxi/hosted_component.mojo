"""Present a laid-out component through the portable native app host.

The component keeps ownership of layout, recipes, state and event policy.
This adapter only maps its existing nodes to host drawing and controls.
"""

from std.collections import List

from . import app_host
from .accessibility import AccessibilitySnapshot
from .column_view import ColumnView
from .component import Component
from .event import (
    ACTION_KIND,
    CLICK_KIND,
    Event,
    POINTER_CANCEL_KIND,
    POINTER_DOWN_KIND,
    POINTER_MOVE_KIND,
    POINTER_UP_KIND,
    SCROLL_KIND,
    TEXT_INPUT_KIND,
    TOUCH_BEGIN_KIND,
    TOUCH_END_KIND,
    TOUCH_UPDATE_KIND,
)
from .geometry import Point, Rect
from .host_metal_scene import HostedMetalCanvasPresenter
from .host_scene_canvas import present_scene_in_rect
from .scrollbar import scroll_overflow_extent
from .scene import Scene
from .style import Color, Style
from .view_node import (
    ViewNode,
    BUTTON_KIND,
    CANVAS_KIND,
    CHECKBOX_KIND,
    COMBO_BOX_KIND,
    DIALOG_KIND,
    IMAGE_KIND,
    LABEL_KIND,
    LIST_KIND,
    MENU_KIND,
    MULTILINE_TEXT_KIND,
    PROGRESS_KIND,
    RADIO_KIND,
    SEPARATOR_KIND,
    SLIDER_KIND,
    SWITCH_KIND,
    TABLE_KIND,
    TABS_KIND,
    TEXT_INPUT_VIEW_KIND,
    TREE_KIND,
)


trait HostedComponentState(Component, Deinitable):
    """A component whose initial per-window state is default constructible."""

    def __init__(out self) raises:
        ...

    def hosted_label_text(mut self, node_id: Int, layout_text: String) -> String:
        """Override when label copy depends on work done during the same frame."""
        _ = node_id
        return layout_text


trait FrameAnimatable(HostedComponentState):
    """Hosted state that advances on each native frame callback."""

    def advance_frame(mut self, dt: Float32) -> Bool:
        ...


trait HostedSceneState(HostedComponentState):
    """Catalog components that paint a portable scene into a canvas node."""

    def scene(mut self, bounds: Rect, canvas_id: Int) -> Scene:
        ...


trait HostedMetalSceneState(HostedSceneState):
    """Scene lessons whose primary canvas targets the Metal offscreen renderer."""

    def metal_canvas_id(self) -> Int:
        ...

    def present_metal_canvas(
        mut self,
        scene: Scene,
        bounds: Rect,
        fill: Color,
        mut presenter: HostedMetalCanvasPresenter,
    ) raises:
        ...


trait HostedMathSceneState(HostedSceneState):
    """Plot-axis style lessons with a native 2D math canvas and plot preview."""

    def math_canvas_id(self) -> Int:
        ...

    def plot_canvas_id(self) -> Int:
        ...

    def pump_math(mut self, view: ColumnView) -> Bool:
        ...

    def present_math_canvas(mut self, view: ColumnView) raises:
        ...

    def present_plot_overlays(mut self, canvas: Rect) raises:
        ...


comptime _HOSTED_POINTER_SLOP_SQ = 64.0


def _hosted_pointer_slop_exceeded(origin: Point, point: Point) -> Bool:
    var dx = point.x - origin.x
    var dy = point.y - origin.y
    return dx * dx + dy * dy > _HOSTED_POINTER_SLOP_SQ


struct HostedPointerTrack(Copyable, Movable):
    """Per-pointer press origin and tap eligibility for one hosted view."""

    var target: Int
    var origin: Point
    var within_slop: Bool

    def __init__(out self, target: Int, origin: Point):
        self.target = target
        self.origin = origin
        self.within_slop = True


struct HostedPointerEntry(Copyable, Movable):
    var pointer_id: Int
    var track: HostedPointerTrack

    def __init__(out self, pointer_id: Int, track: HostedPointerTrack):
        self.pointer_id = pointer_id
        self.track = track.copy()


struct HostedPointerCapture(Movable):
    """Active hosted pointer presses keyed by host pointer id."""

    var entries: List[HostedPointerEntry]

    def __init__(out self):
        self.entries = List[HostedPointerEntry]()

    def reset(mut self):
        self.entries = List[HostedPointerEntry]()

    def _index(self, pointer_id: Int) -> Int:
        for index in range(len(self.entries)):
            if self.entries[index].pointer_id == pointer_id:
                return index
        return -1

    def begin(mut self, pointer_id: Int, target: Int, origin: Point):
        var index = self._index(pointer_id)
        var entry = HostedPointerEntry(pointer_id, HostedPointerTrack(target, origin))
        if index == -1:
            self.entries.append(entry.copy())
        else:
            self.entries[index] = entry^

    def forget(mut self, pointer_id: Int):
        var index = self._index(pointer_id)
        if index == -1:
            return
        var next = List[HostedPointerEntry]()
        for offset in range(len(self.entries)):
            if offset != index:
                next.append(self.entries[offset].copy())
        self.entries = next^

    def note_move(mut self, pointer_id: Int, point: Point):
        var index = self._index(pointer_id)
        if index == -1:
            return
        var track = self.entries[index].track.copy()
        if track.within_slop and _hosted_pointer_slop_exceeded(track.origin, point):
            track.within_slop = False
        self.entries[index].track = track^

    def captured_target(self, pointer_id: Int) -> Int:
        var index = self._index(pointer_id)
        if index == -1:
            return -1
        return self.entries[index].track.target

    def track_for(self, pointer_id: Int) -> Optional[HostedPointerTrack]:
        var index = self._index(pointer_id)
        if index == -1:
            return None
        return self.entries[index].track.copy()


def _default_component[State: HostedComponentState]() raises -> State:
    return State()


struct HostedComponentFrom[
    State: Component & Deinitable, create: def() raises thin -> State
](app_host.HostedApp):
    """Run one component unchanged in each portable native host window."""

    var component: Self.State
    var bounds: Rect
    var pointer_capture: HostedPointerCapture

    def __init__(out self) raises:
        self.component = Self.create()
        self.bounds = Rect(0.0, 0.0, 0.0, 0.0)
        self.pointer_capture = HostedPointerCapture()

    def frame(mut self, width: Float32, height: Float32, top_inset: Float32,
              bottom_inset: Float32, dt: Float32) -> Bool:
        _ = dt
        var top = max(Float32(0.0), top_inset)
        self.bounds = Rect(0.0, top, max(Float32(1.0), width),
                           max(Float32(1.0), height - top - max(Float32(0.0), bottom_inset)))
        try:
            present_component(
                self.component.build(self.bounds),
                self.bounds,
                max(Float32(0.0), bottom_inset),
            )
        except e:
            _ = e
        return False

    def input(mut self, kind: Int32, id: Int32, x: Float32, y: Float32):
        if kind == app_host.ACTION:
            _ = dispatch_component_action(self.component, self.bounds, id, x, y)
            return
        if kind == app_host.SEMANTIC_ACTION:
            _ = dispatch_component_semantic_action(self.component, self.bounds, id, Int32(x))
            return
        _ = dispatch_component_pointer(
            self.component, self.bounds, kind, id, x, y, self.pointer_capture,
        )

    def text_input(mut self, id: Int32, value: String):
        _ = dispatch_component_text(self.component, self.bounds, id, value)


comptime HostedComponent[State: HostedComponentState] = HostedComponentFrom[State, _default_component[State]]


struct HostedAnimatingComponentFrom[
    State: FrameAnimatable, create: def() raises thin -> State
](app_host.HostedApp):
    """Like HostedComponentFrom but drives FRAME_TICK updates from native dt."""

    var component: Self.State
    var bounds: Rect
    var pointer_capture: HostedPointerCapture

    def __init__(out self) raises:
        self.component = Self.create()
        self.bounds = Rect(0.0, 0.0, 0.0, 0.0)
        self.pointer_capture = HostedPointerCapture()

    def frame(mut self, width: Float32, height: Float32, top_inset: Float32,
              bottom_inset: Float32, dt: Float32) -> Bool:
        var top = max(Float32(0.0), top_inset)
        self.bounds = Rect(0.0, top, max(Float32(1.0), width),
                           max(Float32(1.0), height - top - max(Float32(0.0), bottom_inset)))
        var animate = self.component.advance_frame(max(Float32(0.0), dt))
        try:
            present_component(
                self.component.build(self.bounds),
                self.bounds,
                max(Float32(0.0), bottom_inset),
            )
        except e:
            _ = e
        return animate

    def input(mut self, kind: Int32, id: Int32, x: Float32, y: Float32):
        if kind == app_host.ACTION:
            _ = dispatch_component_action(self.component, self.bounds, id, x, y)
            return
        if kind == app_host.SEMANTIC_ACTION:
            _ = dispatch_component_semantic_action(self.component, self.bounds, id, Int32(x))
            return
        _ = dispatch_component_pointer(
            self.component, self.bounds, kind, id, x, y, self.pointer_capture,
        )

    def text_input(mut self, id: Int32, value: String):
        _ = dispatch_component_text(self.component, self.bounds, id, value)


comptime HostedAnimatingComponent[State: FrameAnimatable] = HostedAnimatingComponentFrom[
    State, _default_component[State]
]


struct HostedSceneComponentFrom[
    State: HostedSceneState, create: def() raises thin -> State
](app_host.HostedApp):
    """Hosted catalog apps with software-rasterized plot/scene canvases."""

    var component: Self.State
    var bounds: Rect
    var pointer_capture: HostedPointerCapture

    def __init__(out self) raises:
        self.component = Self.create()
        self.bounds = Rect(0.0, 0.0, 0.0, 0.0)
        self.pointer_capture = HostedPointerCapture()

    def frame(mut self, width: Float32, height: Float32, top_inset: Float32,
              bottom_inset: Float32, dt: Float32) -> Bool:
        _ = dt
        var top = max(Float32(0.0), top_inset)
        self.bounds = Rect(0.0, top, max(Float32(1.0), width),
                           max(Float32(1.0), height - top - max(Float32(0.0), bottom_inset)))
        try:
            present_scene_component(
                self.component, self.bounds, max(Float32(0.0), bottom_inset),
            )
        except e:
            _ = e
        return False

    def input(mut self, kind: Int32, id: Int32, x: Float32, y: Float32):
        if kind == app_host.ACTION:
            _ = dispatch_component_action(self.component, self.bounds, id, x, y)
            return
        if kind == app_host.SEMANTIC_ACTION:
            _ = dispatch_component_semantic_action(self.component, self.bounds, id, Int32(x))
            return
        _ = dispatch_component_pointer(
            self.component, self.bounds, kind, id, x, y, self.pointer_capture,
        )

    def text_input(mut self, id: Int32, value: String):
        _ = dispatch_component_text(self.component, self.bounds, id, value)


comptime HostedSceneComponent[State: HostedSceneState] = HostedSceneComponentFrom[
    State, _default_component[State]
]


struct HostedMetalSceneComponentFrom[
    State: HostedMetalSceneState, create: def() raises thin -> State
](app_host.HostedApp):
    """Hosted catalog apps that replay a canvas scene through Metal when available."""

    var component: Self.State
    var bounds: Rect
    var metal_presenter: HostedMetalCanvasPresenter
    var pointer_capture: HostedPointerCapture

    def __init__(out self) raises:
        self.component = Self.create()
        self.bounds = Rect(0.0, 0.0, 0.0, 0.0)
        self.metal_presenter = HostedMetalCanvasPresenter()
        self.pointer_capture = HostedPointerCapture()

    def frame(mut self, width: Float32, height: Float32, top_inset: Float32,
              bottom_inset: Float32, dt: Float32) -> Bool:
        _ = dt
        var top = max(Float32(0.0), top_inset)
        self.bounds = Rect(0.0, top, max(Float32(1.0), width),
                           max(Float32(1.0), height - top - max(Float32(0.0), bottom_inset)))
        try:
            present_metal_scene_component(
                self.component,
                self.bounds,
                self.metal_presenter,
                max(Float32(0.0), bottom_inset),
            )
        except e:
            _ = e
        return False

    def input(mut self, kind: Int32, id: Int32, x: Float32, y: Float32):
        if kind == app_host.ACTION:
            _ = dispatch_component_action(self.component, self.bounds, id, x, y)
            return
        if kind == app_host.SEMANTIC_ACTION:
            _ = dispatch_component_semantic_action(self.component, self.bounds, id, Int32(x))
            return
        _ = dispatch_component_pointer(
            self.component, self.bounds, kind, id, x, y, self.pointer_capture,
        )

    def text_input(mut self, id: Int32, value: String):
        _ = dispatch_component_text(self.component, self.bounds, id, value)


comptime HostedMetalSceneComponent[State: HostedMetalSceneState] = HostedMetalSceneComponentFrom[
    State, _default_component[State]
]


struct HostedMathSceneComponentFrom[
    State: HostedMathSceneState, create: def() raises thin -> State
](app_host.HostedApp):
    """Scene catalog apps that replay OpenType MATH into the host vector layer."""

    var component: Self.State
    var bounds: Rect
    var pointer_capture: HostedPointerCapture

    def __init__(out self) raises:
        self.component = Self.create()
        self.bounds = Rect(0.0, 0.0, 0.0, 0.0)
        self.pointer_capture = HostedPointerCapture()

    def frame(mut self, width: Float32, height: Float32, top_inset: Float32,
              bottom_inset: Float32, dt: Float32) -> Bool:
        _ = dt
        var top = max(Float32(0.0), top_inset)
        self.bounds = Rect(0.0, top, max(Float32(1.0), width),
                           max(Float32(1.0), height - top - max(Float32(0.0), bottom_inset)))
        var view = self.component.build(self.bounds)
        _ = self.component.pump_math(view)
        try:
            present_component_with_math(
                view, self.component, self.bounds, max(Float32(0.0), bottom_inset),
            )
        except e:
            _ = e
        return False

    def input(mut self, kind: Int32, id: Int32, x: Float32, y: Float32):
        if kind == app_host.ACTION:
            _ = dispatch_component_action(self.component, self.bounds, id, x, y)
            return
        if kind == app_host.SEMANTIC_ACTION:
            _ = dispatch_component_semantic_action(self.component, self.bounds, id, Int32(x))
            return
        _ = dispatch_component_pointer(
            self.component, self.bounds, kind, id, x, y, self.pointer_capture,
        )

    def text_input(mut self, id: Int32, value: String):
        _ = dispatch_component_text(self.component, self.bounds, id, value)


comptime HostedMathSceneComponent[State: HostedMathSceneState] = HostedMathSceneComponentFrom[
    State, _default_component[State]
]


struct HostedAnimatingSceneComponentFrom[
    State: HostedSceneState & FrameAnimatable, create: def() raises thin -> State
](app_host.HostedApp):
    """Scene catalog apps that also advance incremental render on each frame."""

    var component: Self.State
    var bounds: Rect
    var pointer_capture: HostedPointerCapture

    def __init__(out self) raises:
        self.component = Self.create()
        self.bounds = Rect(0.0, 0.0, 0.0, 0.0)
        self.pointer_capture = HostedPointerCapture()

    def frame(mut self, width: Float32, height: Float32, top_inset: Float32,
              bottom_inset: Float32, dt: Float32) -> Bool:
        var top = max(Float32(0.0), top_inset)
        self.bounds = Rect(0.0, top, max(Float32(1.0), width),
                           max(Float32(1.0), height - top - max(Float32(0.0), bottom_inset)))
        var animate = self.component.advance_frame(max(Float32(0.0), dt))
        try:
            present_scene_component(
                self.component, self.bounds, max(Float32(0.0), bottom_inset),
            )
        except e:
            _ = e
        return animate

    def input(mut self, kind: Int32, id: Int32, x: Float32, y: Float32):
        if kind == app_host.ACTION:
            _ = dispatch_component_action(self.component, self.bounds, id, x, y)
            return
        if kind == app_host.SEMANTIC_ACTION:
            _ = dispatch_component_semantic_action(self.component, self.bounds, id, Int32(x))
            return
        _ = dispatch_component_pointer(
            self.component, self.bounds, kind, id, x, y, self.pointer_capture,
        )

    def text_input(mut self, id: Int32, value: String):
        _ = dispatch_component_text(self.component, self.bounds, id, value)


comptime HostedAnimatingSceneComponent[State: HostedSceneState & FrameAnimatable] = HostedAnimatingSceneComponentFrom[
    State, _default_component[State]
]


def _channel(value: Float32) -> UInt32:
    return UInt32(max(0, min(255, Int(value * 255.0 + 0.5))))


def _rgba(color: Color, opacity: Float32 = 1.0) -> UInt32:
    return (_channel(color.red) << 24 | _channel(color.green) << 16
            | _channel(color.blue) << 8 | _channel(color.alpha * opacity))


def _over(color: Color, background: Color, opacity: Float32) -> Color:
    var alpha = max(Float32(0.0), min(Float32(1.0), color.alpha * opacity))
    return Color(color.red * alpha + background.red * (1.0 - alpha),
                 color.green * alpha + background.green * (1.0 - alpha),
                 color.blue * alpha + background.blue * (1.0 - alpha), 1.0)


comptime _HOSTED_SCROLL_TAIL_PADDING = 8.0


def _hosted_measured_content_bottom(view: ColumnView, frame_bounds: Rect) -> Float32:
    """Lowest laid-out interactive edge in scroll content coordinates."""
    var content_bottom = frame_bounds.y
    for index in range(view.child_count()):
        var node = view.child(index)
        var bounds = node.bounds
        if bounds.width <= 0.0 or bounds.height <= 0.0:
            continue
        if node.id > 0:
            content_bottom = max(content_bottom, bounds.y + bounds.height)
    return content_bottom


def hosted_native_scroll_content_height(
    frame_bounds: Rect,
    bottom_inset: Float32,
    content_bottom: Float32,
) -> Float32:
    """Map hosted layout into native scroll content height.

    ``frame_bounds`` is the safe-area interior passed to layout; ``bottom_inset``
    is the host bottom safe inset in ``moxi_app_frame`` units. The returned height
    is in full host viewport coordinates: the full viewport when content fits,
    otherwise the lowest laid-out edge plus bottom inset and trailing padding.
    """
    var layout_height = frame_bounds.height
    var interior_extent = content_bottom - frame_bounds.y
    var host_viewport = (
        layout_height + frame_bounds.y + max(Float32(0.0), bottom_inset)
    )
    if scroll_overflow_extent(interior_extent, layout_height) > 0.0:
        return (
            content_bottom
            + max(Float32(0.0), bottom_inset)
            + _HOSTED_SCROLL_TAIL_PADDING
        )
    return host_viewport


def _publish_content_extent(
    frame_bounds: Rect, bottom_inset: Float32, content_bottom: Float32,
):
    var height = hosted_native_scroll_content_height(
        frame_bounds, bottom_inset, content_bottom,
    )
    app_host.set_content_extent(frame_bounds.width, height)


def _accessibility_snapshot_for_view(view: ColumnView) -> AccessibilitySnapshot:
    """Collect semantics for interactive nodes in the current column tree."""
    var snapshot = AccessibilitySnapshot()
    for index in range(view.child_count()):
        var node = view.child(index)
        if node.id <= 0 or not node.focusable:
            continue
        var semantics = node.semantics
        semantics.bounds = node.bounds
        semantics.enabled = node.enabled
        semantics.checked = node.checked
        semantics.selected = node.semantics.selected or node.checked
        semantics.expanded = node.semantics.expanded
        snapshot.append(semantics)
    return snapshot^


def _publish_hosted_accessibility(view: ColumnView) raises:
    try:
        app_host.publish_accessibility(_accessibility_snapshot_for_view(view))
    except e:
        _ = e


comptime HOSTED_CANVAS_NONE = 0
comptime HOSTED_CANVAS_SCENE = 1
comptime HOSTED_CANVAS_METAL = 2
comptime HOSTED_CANVAS_MATH = 3


struct _HostedPlainState(HostedComponentState):
    """Placeholder state for chrome presentation without scene canvases."""

    def __init__(out self) raises:
        pass

    def build(self, bounds: Rect) -> ColumnView:
        return ColumnView(bounds, 0.0, 0.0)

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        _ = event
        _ = view
        return False


def _canvas_empty_hint(node: ViewNode, fallback: String) -> String:
    var hint = node.semantics.label
    if hint.byte_length() == 0:
        return fallback
    return hint


def _present_panel_node(
    node: ViewNode,
    bounds: Rect,
    style: Style,
    background: Color,
    view: ColumnView,
    id: Int32,
    foreground: UInt32,
):
    """Draw collection and decorative controls that stay in the portable host."""
    if node.kind == SLIDER_KIND:
        _box(bounds, style, background)
        app_host.slider(
            id,
            bounds.x,
            bounds.y,
            bounds.width,
            bounds.height,
            node.text,
            node.progress,
            _rgba(view.theme.tokens.colors.primary),
            _rgba(style.fill, style.opacity),
        )
        app_host.control_state(id, node.enabled, False)
    elif (
        node.kind == LIST_KIND
        or node.kind == TABLE_KIND
        or node.kind == TREE_KIND
        or node.kind == COMBO_BOX_KIND
        or node.kind == MENU_KIND
        or node.kind == TABS_KIND
        or node.kind == DIALOG_KIND
        or node.kind == RADIO_KIND
        or node.kind == IMAGE_KIND
    ):
        _box(bounds, style, background)
        if node.semantics.selected or node.checked:
            var accent = view.theme.tokens.colors.primary
            app_host.rect(
                bounds.x + 2.0,
                bounds.y + 2.0,
                max(Float32(0.0), bounds.width - 4.0),
                max(Float32(0.0), bounds.height - 4.0),
                max(Float32(0.0), style.corner_radius - 2.0),
                _rgba(accent, 0.28),
            )
        var glyph = String("")
        if node.semantics.selected or node.checked:
            glyph = "✓"
        elif node.semantics.expanded:
            glyph = "▼"
        app_host.button(
            id,
            bounds.x,
            bounds.y,
            bounds.width,
            bounds.height,
            node.text,
            glyph,
            Int32(app_host.STYLE_SECONDARY),
            UInt32(0),
            foreground,
            style.corner_radius,
        )
        app_host.control_state(
            id,
            node.enabled,
            node.semantics.selected or node.checked or node.semantics.expanded,
        )

def _box(bounds: Rect, style: Style, background: Color):
    """Paint recipe geometry below a transparent native action control."""
    var fill = _over(style.fill, background, style.opacity)
    var border = min(style.border_width, min(bounds.width, bounds.height) * 0.5)
    if border > 0.0 and style.border.alpha > 0.0:
        app_host.rect(bounds.x, bounds.y, bounds.width, bounds.height,
                      style.corner_radius, _rgba(style.border, style.opacity))
        var inner_width = bounds.width - border * 2.0
        var inner_height = bounds.height - border * 2.0
        if inner_width > 0.0 and inner_height > 0.0:
            app_host.rect(bounds.x + border, bounds.y + border, inner_width,
                          inner_height, max(Float32(0.0), style.corner_radius - border),
                          _rgba(fill))
    elif style.fill.alpha > 0.0:
        app_host.rect(bounds.x, bounds.y, bounds.width, bounds.height,
                      style.corner_radius, _rgba(fill))


def present_math_scene_component[State: HostedMathSceneState](
    mut state: State, bounds: Rect, bottom_inset: Float32 = 0.0,
) raises:
    """Present layout chrome, native math canvases, and plot scenes."""
    var view = state.build(bounds)
    present_component_with_math(view, state, bounds, bottom_inset)


def present_metal_scene_component[State: HostedMetalSceneState](
    mut state: State,
    bounds: Rect,
    mut metal_presenter: HostedMetalCanvasPresenter,
    bottom_inset: Float32 = 0.0,
) raises:
    """Present chrome and route the Metal lesson canvas through the GPU renderer."""
    var view = state.build(bounds)
    present_component_with_metal(
        view, state, bounds, state.metal_canvas_id(), metal_presenter, bottom_inset,
    )


def present_scene_component[State: HostedSceneState](
    mut state: State, bounds: Rect, bottom_inset: Float32 = 0.0,
) raises:
    """Present layout chrome plus any canvas scenes owned by the component."""
    var view = state.build(bounds)
    present_component(view, state, bounds, bottom_inset)


def _present_hosted_plain_canvas(
    node: ViewNode,
    bounds: Rect,
    style: Style,
    background: Color,
    id: Int32,
    foreground: UInt32,
    empty_canvas_hint: String,
):
    """Placeholder copy for hosts without scene providers."""
    _box(bounds, style, background)
    var hint = _canvas_empty_hint(node, empty_canvas_hint)
    app_host.text(
        id,
        bounds.x + 8.0,
        bounds.y + 8.0,
        bounds.width - 16.0,
        bounds.height - 16.0,
        hint,
        style.font_size,
        color=foreground,
    )


def _present_hosted_scene_canvas[State: HostedSceneState](
    mut state: State,
    node: ViewNode,
    bounds: Rect,
    style: Style,
    background: Color,
    id: Int32,
    foreground: UInt32,
    empty_canvas_hint: String,
) raises:
    _box(bounds, style, background)
    var scene = state.scene(bounds, Int(node.id))
    if scene.count() > 0:
        present_scene_in_rect(scene, bounds, style.fill)
    else:
        var hint = _canvas_empty_hint(node, empty_canvas_hint)
        app_host.text(
            id,
            bounds.x + 8.0,
            bounds.y + 8.0,
            bounds.width - 16.0,
            bounds.height - 16.0,
            hint,
            style.font_size,
            color=foreground,
        )


def _present_hosted_metal_canvas[State: HostedMetalSceneState](
    mut state: State,
    node: ViewNode,
    bounds: Rect,
    style: Style,
    background: Color,
    id: Int32,
    foreground: UInt32,
    metal_canvas_id: Int,
    mut metal_presenter: HostedMetalCanvasPresenter,
) raises:
    _box(bounds, style, background)
    var canvas_id = Int(node.id)
    var scene = state.scene(bounds, canvas_id)
    if scene.count() > 0:
        if metal_canvas_id >= 0 and canvas_id == metal_canvas_id:
            state.present_metal_canvas(scene, bounds, style.fill, metal_presenter)
        else:
            present_scene_in_rect(scene, bounds, style.fill)
    else:
        var hint = _canvas_empty_hint(node, "Canvas")
        app_host.text(
            id,
            bounds.x + 8.0,
            bounds.y + 8.0,
            bounds.width - 16.0,
            bounds.height - 16.0,
            hint,
            style.font_size,
            color=foreground,
        )


def _present_hosted_math_canvas[State: HostedMathSceneState](
    mut state: State,
    node: ViewNode,
    bounds: Rect,
    style: Style,
    background: Color,
    id: Int32,
    foreground: UInt32,
    view: ColumnView,
) raises:
    _box(bounds, style, background)
    var canvas_id = Int(node.id)
    if canvas_id == state.math_canvas_id():
        state.present_math_canvas(view)
        return
    if canvas_id == state.plot_canvas_id():
        var plot_scene = state.scene(bounds, canvas_id)
        if plot_scene.count() > 0:
            present_scene_in_rect(plot_scene, bounds, style.fill)
        state.present_plot_overlays(bounds)
        return
    var extra_scene = state.scene(bounds, canvas_id)
    if extra_scene.count() > 0:
        present_scene_in_rect(extra_scene, bounds, style.fill)
    else:
        var hint = _canvas_empty_hint(node, "Canvas")
        app_host.text(
            id,
            bounds.x + 8.0,
            bounds.y + 8.0,
            bounds.width - 16.0,
            bounds.height - 16.0,
            hint,
            style.font_size,
            color=foreground,
        )


def _present_hosted_control_node[State: HostedComponentState](
    mut state: State,
    node: ViewNode,
    bounds: Rect,
    style: Style,
    background: Color,
    view: ColumnView,
    id: Int32,
    foreground: UInt32,
    dynamic_labels: Bool,
):
    """Present a single non-canvas node through the portable host."""
    if node.kind == LABEL_KIND:
        var inset: Float32 = 0.0
        var alignment = Int32(app_host.ALIGN_LEFT)
        if node.badge_label:
            _box(bounds, style, background)
            inset = 12.0
            alignment = Int32(app_host.ALIGN_CENTER)
        var label_text = node.text
        if dynamic_labels:
            label_text = state.hosted_label_text(Int(node.id), node.text)
        if bounds.width > inset * 2.0 and label_text.byte_length() > 0:
            app_host.text(id, bounds.x + inset, bounds.y,
                          bounds.width - inset * 2.0, bounds.height,
                          label_text, style.font_size, align=alignment,
                          color=foreground)
    elif node.kind == BUTTON_KIND or node.kind == CHECKBOX_KIND:
        _box(bounds, style, background)
        var glyph = String("")
        if node.kind == CHECKBOX_KIND:
            glyph = "☑" if node.checked else "☐"
        elif node.semantics.selected:
            glyph = "✓"
        app_host.button(id, bounds.x, bounds.y, bounds.width, bounds.height,
                        node.text, glyph, Int32(app_host.STYLE_PRIMARY),
                        UInt32(0), foreground, style.corner_radius)
        app_host.control_state(id, node.enabled,
                               node.checked if node.kind == CHECKBOX_KIND else node.semantics.selected)
    elif node.kind == SWITCH_KIND:
        app_host.switch_control(id, bounds.x, bounds.y, bounds.width,
                                bounds.height, node.text, node.checked,
                                foreground, _rgba(view.theme.tokens.colors.primary))
        app_host.control_state(id, node.enabled, node.checked)
    elif node.kind == TEXT_INPUT_VIEW_KIND or node.kind == MULTILINE_TEXT_KIND:
        app_host.text_field(
            id,
            bounds.x,
            bounds.y,
            bounds.width,
            bounds.height,
            node.text,
            node.semantics.hint,
            node.semantics.label,
            style.font_size,
            _rgba(style.fill, style.opacity),
            foreground,
            _rgba(style.border, style.opacity),
            style.corner_radius,
            multiline=(node.kind == MULTILINE_TEXT_KIND),
        )
        app_host.control_state(id, node.enabled, False)
    elif node.kind == PROGRESS_KIND:
        _box(bounds, style, background)
        var fraction = max(Float32(0.0), min(Float32(1.0), node.progress))
        if fraction > 0.0:
            var fill_bounds = Rect(
                bounds.x + 2.0,
                bounds.y + 2.0,
                max(Float32(0.0), (bounds.width - 4.0) * fraction),
                max(Float32(0.0), bounds.height - 4.0),
            )
            if fill_bounds.width > 0.0 and fill_bounds.height > 0.0:
                var fill = view.theme.tokens.colors.primary
                app_host.rect(
                    fill_bounds.x,
                    fill_bounds.y,
                    fill_bounds.width,
                    fill_bounds.height,
                    max(Float32(0.0), style.corner_radius - 2.0),
                    _rgba(fill),
                )
        if bounds.width > 8.0 and node.text.byte_length() > 0:
            # Paint on the canvas after the fill; style.text is often the bar tint.
            var caption = _rgba(view.theme.tokens.colors.text)
            app_host.text(
                Int32(0),
                bounds.x + 8.0,
                bounds.y,
                bounds.width - 16.0,
                bounds.height,
                node.text,
                style.font_size,
                color=caption,
            )
    elif (
        node.kind == SLIDER_KIND
        or node.kind == LIST_KIND
        or node.kind == TABLE_KIND
        or node.kind == TREE_KIND
        or node.kind == COMBO_BOX_KIND
        or node.kind == MENU_KIND
        or node.kind == TABS_KIND
        or node.kind == DIALOG_KIND
        or node.kind == RADIO_KIND
        or node.kind == IMAGE_KIND
    ):
        _present_panel_node(node, bounds, style, background, view, id, foreground)
    elif node.kind == SEPARATOR_KIND:
        app_host.rect(bounds.x, bounds.y, bounds.width, bounds.height,
                      style.corner_radius, _rgba(style.fill, style.opacity))


def _present_hosted_plain_chrome(
    view: ColumnView,
    frame_bounds: Rect,
    empty_canvas_hint: String,
    bottom_inset: Float32,
) raises:
    """Present layout chrome with placeholder canvases only."""
    var state = _HostedPlainState()
    var background = view.surface_style.fill
    app_host.begin(_rgba(background))
    for index in range(view.child_count()):
        var node = view.child(index)
        var bounds = node.bounds
        var style = node.style
        if bounds.width <= 0.0 or bounds.height <= 0.0:
            continue
        var id = Int32(node.id)
        var foreground = _rgba(style.text, style.opacity)
        if node.kind == CANVAS_KIND:
            _present_hosted_plain_canvas(
                node, bounds, style, background, id, foreground, empty_canvas_hint,
            )
        else:
            _present_hosted_control_node(
                state, node, bounds, style, background, view, id, foreground, False,
            )
    _publish_hosted_accessibility(view)
    _publish_content_extent(
        frame_bounds,
        bottom_inset,
        _hosted_measured_content_bottom(view, frame_bounds),
    )
    app_host.end()


def _present_hosted_scene_chrome[State: HostedSceneState](
    view: ColumnView,
    mut state: State,
    frame_bounds: Rect,
    empty_canvas_hint: String,
    bottom_inset: Float32,
) raises:
    var background = view.surface_style.fill
    app_host.begin(_rgba(background))
    for index in range(view.child_count()):
        var node = view.child(index)
        var bounds = node.bounds
        var style = node.style
        if bounds.width <= 0.0 or bounds.height <= 0.0:
            continue
        if node.kind != CANVAS_KIND:
            continue
        _present_hosted_scene_canvas(
            state,
            node,
            bounds,
            style,
            background,
            Int32(node.id),
            _rgba(style.text, style.opacity),
            empty_canvas_hint,
        )
    for index in range(view.child_count()):
        var node = view.child(index)
        var bounds = node.bounds
        var style = node.style
        if bounds.width <= 0.0 or bounds.height <= 0.0:
            continue
        var id = Int32(node.id)
        var foreground = _rgba(style.text, style.opacity)
        if node.kind == CANVAS_KIND:
            continue
        _present_hosted_control_node(
            state, node, bounds, style, background, view, id, foreground, True,
        )
    _publish_hosted_accessibility(view)
    _publish_content_extent(
        frame_bounds,
        bottom_inset,
        _hosted_measured_content_bottom(view, frame_bounds),
    )
    app_host.end()


def _present_hosted_metal_chrome[State: HostedMetalSceneState](
    view: ColumnView,
    mut state: State,
    frame_bounds: Rect,
    metal_canvas_id: Int,
    mut metal_presenter: HostedMetalCanvasPresenter,
    bottom_inset: Float32,
) raises:
    var background = view.surface_style.fill
    app_host.begin(_rgba(background))
    for index in range(view.child_count()):
        var node = view.child(index)
        var bounds = node.bounds
        var style = node.style
        if bounds.width <= 0.0 or bounds.height <= 0.0:
            continue
        var id = Int32(node.id)
        var foreground = _rgba(style.text, style.opacity)
        if node.kind == CANVAS_KIND:
            _present_hosted_metal_canvas(
                state,
                node,
                bounds,
                style,
                background,
                id,
                foreground,
                metal_canvas_id,
                metal_presenter,
            )
        else:
            _present_hosted_control_node(
                state, node, bounds, style, background, view, id, foreground, True,
            )
    _publish_hosted_accessibility(view)
    _publish_content_extent(
        frame_bounds,
        bottom_inset,
        _hosted_measured_content_bottom(view, frame_bounds),
    )
    app_host.end()


def _present_hosted_math_chrome[State: HostedMathSceneState](
    view: ColumnView,
    mut state: State,
    frame_bounds: Rect,
    bottom_inset: Float32,
) raises:
    var background = view.surface_style.fill
    app_host.begin(_rgba(background))
    try:
        for index in range(view.child_count()):
            var node = view.child(index)
            var bounds = node.bounds
            var style = node.style
            if bounds.width <= 0.0 or bounds.height <= 0.0:
                continue
            var id = Int32(node.id)
            var foreground = _rgba(style.text, style.opacity)
            if node.kind == CANVAS_KIND:
                _present_hosted_math_canvas(
                    state, node, bounds, style, background, id, foreground, view,
                )
            else:
                _present_hosted_control_node(
                    state, node, bounds, style, background, view, id, foreground, True,
                )
        _publish_hosted_accessibility(view)
        _publish_content_extent(
            frame_bounds,
            bottom_inset,
            _hosted_measured_content_bottom(view, frame_bounds),
        )
    finally:
        app_host.end()


def present_component_with_math[State: HostedMathSceneState](
    view: ColumnView, mut state: State, frame_bounds: Rect, bottom_inset: Float32 = 0.0,
) raises:
    """Like present_component but routes math/plot canvases to native MATH replay."""
    _present_hosted_math_chrome(view, state, frame_bounds, bottom_inset)


def present_component_with_metal[State: HostedMetalSceneState](
    view: ColumnView,
    mut state: State,
    frame_bounds: Rect,
    metal_canvas_id: Int,
    mut metal_presenter: HostedMetalCanvasPresenter,
    bottom_inset: Float32 = 0.0,
) raises:
    """Like present_component but one canvas id may target the Metal renderer."""
    _present_hosted_metal_chrome(
        view, state, frame_bounds, metal_canvas_id, metal_presenter, bottom_inset,
    )


def present_component[State: HostedSceneState](
    view: ColumnView,
    mut state: State,
    frame_bounds: Rect,
    bottom_inset: Float32 = 0.0,
) raises:
    """Present chrome and rasterize each declared canvas through the host bitmap."""
    _present_hosted_scene_chrome(
        view, state, frame_bounds, "Canvas (host paints on desktop)", bottom_inset,
    )


def present_component(
    view: ColumnView, frame_bounds: Rect, bottom_inset: Float32 = 0.0,
) raises:
    """Present nodes without canvas scene providers (placeholders only)."""
    _present_hosted_plain_chrome(
        view, frame_bounds, "Canvas (host paints on desktop)", bottom_inset,
    )


def _pointer_event_kind(kind: Int32) -> Int:
    if kind == app_host.POINTER_DOWN or kind == app_host.TOUCH_BEGIN:
        return POINTER_DOWN_KIND
    if kind == app_host.POINTER_UP or kind == app_host.TOUCH_END:
        return POINTER_UP_KIND
    if kind == app_host.POINTER_MOVE or kind == app_host.TOUCH_UPDATE:
        return POINTER_MOVE_KIND
    if kind == app_host.POINTER_CANCEL:
        return POINTER_CANCEL_KIND
    return -1


def _hosted_pointer_is_tap(start: Point, end: Point) -> Bool:
    var dx = end.x - start.x
    var dy = end.y - start.y
    return dx * dx + dy * dy <= _HOSTED_POINTER_SLOP_SQ


def _hosted_capture_target(view: ColumnView, target: Int) -> Bool:
    for index in range(view.child_count()):
        var node = view.child(index)
        if node.id == target:
            return node.enabled
    return False


def _hosted_activation_kind(node: ViewNode) -> Int:
    if node.kind == SLIDER_KIND:
        return ACTION_KIND
    return CLICK_KIND


def _hosted_should_synthesize_click(
    view: ColumnView, track: HostedPointerTrack, release_target: Int, release: Point,
) -> Bool:
    if not track.within_slop or not _hosted_pointer_is_tap(track.origin, release):
        return False
    if release_target != track.target:
        return False
    for index in range(view.child_count()):
        var node = view.child(index)
        if node.id != track.target:
            continue
        if not node.enabled:
            return False
        if node.kind == CANVAS_KIND:
            # Scene canvases opt in to tap activation with an explicit action.
            return node.action_id >= 0
        if node.kind == SLIDER_KIND:
            return False
        return True
    return False


def _hosted_hit_test(view: ColumnView, point: Point) -> Int:
    """Match hosted presentation in native scroll-content coordinates."""
    # Hosted presenters emit every node into one native scrolling surface.
    # ColumnView's root/ancestor viewport clips would reject visible content
    # after the native host scrolls it into view.
    var index = view.child_count() - 1
    while index >= 0:
        var node = view.child(index)
        if node.focusable and node.enabled and node.bounds.contains(point):
            return node.id
        index -= 1
    return -1


def dispatch_component_pointer[State: Component](
    mut state: State,
    bounds: Rect,
    kind: Int32,
    pointer_id: Int32,
    x: Float32,
    y: Float32,
    mut capture: HostedPointerCapture,
) -> Bool:
    """Forward host pointers through press/move/release and synthesize clicks."""
    var event_kind = _pointer_event_kind(kind)
    if event_kind < 0:
        return False
    var view = state.build(bounds)
    var point = Point(x, y)
    var pid = Int(pointer_id)
    var event = Event()
    event.position = point
    event.pointer_id = pid
    var handled = False
    if event_kind == POINTER_DOWN_KIND:
        capture.forget(pid)
        var target = _hosted_hit_test(view, point)
        event.kind = POINTER_DOWN_KIND
        event.target = target
        if target != -1 and _hosted_capture_target(view, target):
            capture.begin(pid, target, point)
        handled = state.update(event, view)
    elif event_kind == POINTER_MOVE_KIND:
        capture.note_move(pid, point)
        var captured = capture.captured_target(pid)
        event.kind = POINTER_MOVE_KIND
        event.target = captured if captured != -1 else _hosted_hit_test(view, point)
        handled = state.update(event, view)
    elif event_kind == POINTER_UP_KIND:
        capture.note_move(pid, point)
        var track = capture.track_for(pid)
        var release_target = _hosted_hit_test(view, point)
        event.kind = POINTER_UP_KIND
        if track:
            event.target = track.value().target
        else:
            event.target = release_target
        var synthesize_click = track and _hosted_should_synthesize_click(
            view, track.value(), release_target, point,
        )
        var click = Event()
        if synthesize_click:
            for index in range(view.child_count()):
                var node = view.child(index)
                if node.id != track.value().target:
                    continue
                click.kind = _hosted_activation_kind(node)
                click.target = node.id
                click.position = point
                click.pointer_id = pid
                click.action_id = node.action_id
                if node.kind == CANVAS_KIND:
                    # Match App: a canvas tap has one terminal click event.
                    # Sending up first can dismiss popup input capture before
                    # its click and activate the content underneath it.
                    event = click
                    synthesize_click = False
                break
        handled = state.update(event, view)
        if synthesize_click:
            handled = state.update(click, view) or handled
        capture.forget(pid)
    elif event_kind == POINTER_CANCEL_KIND:
        var captured = capture.captured_target(pid)
        event.kind = POINTER_CANCEL_KIND
        event.target = captured if captured != -1 else _hosted_hit_test(view, point)
        handled = state.update(event, view)
        capture.forget(pid)
    return handled


def dispatch_component_action[State: Component](
    mut state: State, bounds: Rect, id: Int32, value: Float32 = 0.0, y: Float32 = 0.0,
) -> Bool:
    """Route a native control action through the component update path."""
    _ = y
    var view = state.build(bounds)
    for index in range(view.child_count()):
        var node = view.child(index)
        if node.id != Int(id) or not node.enabled:
            continue
        if node.kind == SLIDER_KIND:
            var event = Event()
            event.kind = ACTION_KIND
            event.target = node.id
            event.position = Point(value, 0.0)
            return state.update(event, view)
        var event = Event()
        event.kind = _hosted_activation_kind(node)
        event.target = node.id
        event.action_id = node.action_id
        return state.update(event, view)
    return False


def dispatch_component_semantic_action[State: Component](
    mut state: State, bounds: Rect, id: Int32, action: Int32,
) -> Bool:
    """Route VoiceOver or web accessibility actions into component policy."""
    if action == 0:
        return False
    var view = state.build(bounds)
    for index in range(view.child_count()):
        var node = view.child(index)
        if node.id != Int(id) or not node.enabled:
            continue
        var event = Event()
        event.kind = ACTION_KIND
        event.target = node.id
        event.action_id = Int(action)
        return state.update(event, view)
    return False


def dispatch_component_text[State: Component](
    mut state: State, bounds: Rect, id: Int32, value: String,
) -> Bool:
    """Replace a native field's committed value using codepoint-safe input."""
    var view = state.build(bounds)
    for index in range(view.child_count()):
        var node = view.child(index)
        if node.id != Int(id) or not node.enabled:
            continue
        if node.kind != TEXT_INPUT_VIEW_KIND and node.kind != MULTILINE_TEXT_KIND:
            continue
        if node.text == value:
            return False
        var event = Event()
        event.kind = TEXT_INPUT_KIND
        event.target = node.id
        event.text = value
        event.replacement_start = 0
        event.replacement_end = node.text.count_codepoints()
        return state.update(event, view)
    return False
