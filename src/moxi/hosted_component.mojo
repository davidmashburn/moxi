"""Present a laid-out component through the portable native app host.

The component keeps ownership of layout, recipes, state and event policy.
This adapter only maps its existing nodes to host drawing and controls.
"""

from . import app_host
from .column_view import ColumnView
from .component import Component
from .event import ACTION_KIND, Event, TEXT_INPUT_KIND
from .geometry import Rect
from .style import Color, Style
from .view_node import (
    BUTTON_KIND,
    CHECKBOX_KIND,
    LABEL_KIND,
    SEPARATOR_KIND,
    SWITCH_KIND,
    TEXT_INPUT_VIEW_KIND,
)


trait HostedComponentState(Component, Deinitable):
    """A component whose initial per-window state is default constructible."""

    def __init__(out self):
        ...


struct HostedComponent[State: HostedComponentState](app_host.HostedApp):
    """Run one component unchanged in each portable native host window."""

    var component: Self.State
    var bounds: Rect

    def __init__(out self):
        self.component = Self.State()
        self.bounds = Rect(0.0, 0.0, 0.0, 0.0)

    def frame(mut self, width: Float32, height: Float32, top_inset: Float32,
              bottom_inset: Float32, dt: Float32) -> Bool:
        _ = dt
        var top = max(Float32(0.0), top_inset)
        self.bounds = Rect(0.0, top, max(Float32(1.0), width),
                           max(Float32(1.0), height - top - max(Float32(0.0), bottom_inset)))
        present_component(self.component.build(self.bounds))
        return False

    def input(mut self, kind: Int32, id: Int32, x: Float32, y: Float32):
        _ = x
        _ = y
        if kind == app_host.ACTION:
            _ = dispatch_component_action(self.component, self.bounds, id)

    def text_input(mut self, id: Int32, value: String):
        _ = dispatch_component_text(self.component, self.bounds, id, value)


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


def present_component(view: ColumnView):
    """Present the component's labels, recipes, toggles and editable inputs."""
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
        if node.kind == LABEL_KIND:
            var inset: Float32 = 0.0
            var alignment = Int32(app_host.ALIGN_LEFT)
            if node.badge_label:
                _box(bounds, style, background)
                inset = 12.0
                alignment = Int32(app_host.ALIGN_CENTER)
            if bounds.width > inset * 2.0 and node.text.byte_length() > 0:
                app_host.text(id, bounds.x + inset, bounds.y,
                              bounds.width - inset * 2.0, bounds.height,
                              node.text, style.font_size, align=alignment,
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
        elif node.kind == TEXT_INPUT_VIEW_KIND:
            app_host.text_field(id, bounds.x, bounds.y, bounds.width, bounds.height,
                                node.text, node.semantics.hint, node.semantics.label,
                                style.font_size, _rgba(style.fill, style.opacity),
                                foreground, _rgba(style.border, style.opacity),
                                style.corner_radius)
            app_host.control_state(id, node.enabled, False)
        elif node.kind == SEPARATOR_KIND:
            app_host.rect(bounds.x, bounds.y, bounds.width, bounds.height,
                          style.corner_radius, _rgba(style.fill, style.opacity))
    app_host.end()


def dispatch_component_action[State: Component](
    mut state: State, bounds: Rect, id: Int32,
) -> Bool:
    """Route a native action through the component's existing update method."""
    var view = state.build(bounds)
    for index in range(view.child_count()):
        var node = view.child(index)
        if node.id != Int(id) or not node.enabled:
            continue
        if node.kind != BUTTON_KIND and node.kind != CHECKBOX_KIND and node.kind != SWITCH_KIND:
            return False
        var event = Event()
        event.kind = ACTION_KIND
        event.target = node.id
        event.action_id = node.action_id
        return state.update(event, view)
    return False


def dispatch_component_text[State: Component](
    mut state: State, bounds: Rect, id: Int32, value: String,
) -> Bool:
    """Replace a native field's committed value using codepoint-safe input."""
    var view = state.build(bounds)
    for index in range(view.child_count()):
        var node = view.child(index)
        if node.id != Int(id) or not node.enabled or node.kind != TEXT_INPUT_VIEW_KIND:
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
