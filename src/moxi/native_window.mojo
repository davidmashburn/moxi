"""Backend-neutral transport for Moxi's native window C ABI."""

from std.ffi import external_call
from .backend import (
    BACKEND_MACOS_APPKIT,
    BackendCapabilities,
    backend_capabilities,
)
from .accessibility import AccessibilitySnapshot
from .event import (
    NONE_KIND,
    CLICK_KIND,
    COMPOSITION_END_KIND,
    COMPOSITION_UPDATE_KIND,
    KEY_DOWN_KIND,
    POINTER_MOVE_KIND,
    POINTER_DOWN_KIND,
    POINTER_UP_KIND,
    SCROLL_KIND,
    DRAG_BEGIN_KIND,
    DRAG_UPDATE_KIND,
    DROP_KIND,
    POINTER_CANCEL_KIND,
    ACTION_KIND,
    FOCUS_KIND,
    TEXT_INPUT_KIND,
    WINDOW_RESIZED_KIND,
    ClickEvent,
    CompositionEvent,
    Event,
    KeyEvent,
    PointerEvent,
    ResizeEvent,
    ScrollEvent,
    DragEvent,
    SemanticActionEvent,
    FocusEvent,
    TextInputEvent,
)
from .segment_canvas import SegmentCanvasPainter
from .geometry import Point, Rect, Size
from .paint import PANEL_KIND, SURFACE_KIND, PaintCommand, Renderer
from .resources import ImageResource
from .raster import RasterImage
from .label_font import LABEL_FONT, label_ink
from .scene import (
    SCENE_BITMAP,
    SCENE_CLIP,
    SCENE_POP_CLIP,
    SCENE_LINE,
    SCENE_RECT,
    SCENE_ROUNDED_RECT,
    SCENE_TEXT,
    SceneCommand,
    Scene,
    SceneRenderer,
)
from .style import Color
from .view_node import (
    BADGE_HORIZONTAL_PADDING,
    BUTTON_KIND,
    CHECKBOX_KIND,
    LABEL_KIND,
    PROGRESS_KIND,
    TEXT_INPUT_VIEW_KIND,
    SLIDER_KIND,
    SWITCH_KIND,
    RADIO_KIND,
    IMAGE_KIND,
    MULTILINE_TEXT_KIND,
    COMBO_BOX_KIND,
    LIST_KIND,
    TABLE_KIND,
    TREE_KIND,
    MENU_KIND,
    DIALOG_KIND,
    TABS_KIND,
    CANVAS_KIND,
    SEPARATOR_KIND,
    SCROLLBAR_KIND,
)
from .native_widgets import (
    NATIVE_WIDGET_CANVAS,
    NATIVE_WIDGET_COMBO_BOX,
    NATIVE_WIDGET_DIALOG,
    NATIVE_WIDGET_LIST,
    NATIVE_WIDGET_MENU,
    NATIVE_WIDGET_SEPARATOR,
    NATIVE_WIDGET_TABLE,
    NATIVE_WIDGET_TABS,
    NATIVE_WIDGET_TREE,
    NativeWidgetRegistry,
)
from .window import WindowBackend, WindowConfig
from .frame import SurfaceMetrics
from .backend import HostCapabilities


def publish_native_accessibility(snapshot: AccessibilitySnapshot) raises:
    """Publish the semantic projection without finishing or presenting paint."""
    external_call["moxi_window_begin_accessibility", NoneType]()
    for index in range(snapshot.count()):
        var node = snapshot.node(index)
        var label = node.label
        var value = node.value
        var hint = node.hint
        var c_label = label.as_c_string_span()
        var c_value = value.as_c_string_span()
        var c_hint = hint.as_c_string_span()
        var enabled = 0
        var focused = 0
        var selected = 0
        var checked = 0
        var expanded = 0
        var has_value_range = 0
        if node.enabled:
            enabled = 1
        if node.focused:
            focused = 1
        if node.selected:
            selected = 1
        if node.checked:
            checked = 1
        if node.expanded:
            expanded = 1
        if node.has_value_range:
            has_value_range = 1
        external_call["moxi_window_set_accessibility_at", NoneType](
            Int32(index),
            Int32(node.id),
            Int32(node.parent_id),
            Int32(node.role),
            c_label.ptr(),
            c_value.ptr(),
            c_hint.ptr(),
            node.bounds.x,
            node.bounds.y,
            node.bounds.width,
            node.bounds.height,
            # C int arguments must stay 32-bit, including stack arguments.
            # Mojo Int here corrupts later fields on Apple ARM64.
            Int32(enabled),
            Int32(focused),
            Int32(selected),
            Int32(checked),
            Int32(expanded),
            Int32(has_value_range),
            node.value_min,
            node.value_max,
            node.value_now,
            Int32(node.actions),
        )
    external_call["moxi_window_end_accessibility", NoneType]()


struct NativeRenderer[backend_kind: Int](Renderer):
    """Submits Moxi paint commands to the active native canvas."""

    var native_widgets: NativeWidgetRegistry
    var present_on_end_frame: Bool
    var canvas_placeholders: Bool

    def __init__(out self, *, present_on_end_frame: Bool = True, canvas_placeholders: Bool = True):
        self.native_widgets = NativeWidgetRegistry()
        self.present_on_end_frame = present_on_end_frame
        self.canvas_placeholders = canvas_placeholders

    def backend_capabilities(self) -> BackendCapabilities:
        return backend_capabilities(Self.backend_kind)

    def register_image(mut self, resource: ImageResource) raises:
        """Resolve an application image before it appears in a frame."""
        var source = resource.source
        var c_source = source.as_c_string_span()
        external_call["moxi_window_register_image", NoneType](
            Int32(resource.id),
            c_source.ptr(),
        )

    def begin_frame(mut self) raises:
        external_call["moxi_window_begin_frame", NoneType]()

    def update_accessibility(mut self, snapshot: AccessibilitySnapshot) raises:
        """Compatibility renderer facet; native hosts publish semantics directly."""
        self.native_widgets.sync(snapshot)
        publish_native_accessibility(snapshot)

    def end_frame(mut self) raises:
        """Present now, or let a canvas host present the composed frame once."""
        if self.present_on_end_frame:
            external_call["moxi_window_end_frame", NoneType]()

    def native_widget_count(self) -> Int:
        """Return the semantic widgets available to the native presenter."""
        return self.native_widgets.count()

    def set_clip(self, command: PaintCommand) raises:
        """Pass a per-command clip to the native slot retained for deferred painting."""
        var enabled = 0
        if command.has_clip:
            enabled = 1
        external_call["moxi_window_set_clip", NoneType](
            enabled,
            command.clip_bounds.x,
            command.clip_bounds.y,
            command.clip_bounds.width,
            command.clip_bounds.height,
        )

    def draw(mut self, command: PaintCommand) raises:
        self.set_clip(command)
        if command.kind == SURFACE_KIND:
            self.draw_surface(command)
        elif command.kind == PANEL_KIND:
            self.draw_panel(command)
        elif command.kind == LABEL_KIND:
            self.draw_label(command)
        elif command.kind == BUTTON_KIND:
            self.draw_button(command)
        elif command.kind == TEXT_INPUT_VIEW_KIND:
            self.draw_text_input(command)
        elif command.kind == CHECKBOX_KIND:
            self.draw_checkbox(command)
        elif command.kind == PROGRESS_KIND:
            self.draw_progress(command)
        elif command.kind == SLIDER_KIND:
            self.draw_slider(command)
        elif command.kind == SWITCH_KIND:
            self.draw_switch(command)
        elif command.kind == RADIO_KIND:
            self.draw_radio(command)
        elif command.kind == IMAGE_KIND:
            self.draw_image(command)
        elif command.kind == MULTILINE_TEXT_KIND:
            self.draw_multiline_text(command)
        elif command.kind == COMBO_BOX_KIND:
            self.draw_combo_box(command)
        elif command.kind == LIST_KIND:
            self.draw_list(command)
        elif command.kind == TABLE_KIND:
            self.draw_table(command)
        elif command.kind == TREE_KIND:
            self.draw_tree(command)
        elif command.kind == MENU_KIND:
            self.draw_menu(command)
        elif command.kind == DIALOG_KIND:
            self.draw_dialog(command)
        elif command.kind == TABS_KIND:
            self.draw_tabs(command)
        elif command.kind == CANVAS_KIND:
            self.draw_canvas(command)
        elif command.kind == SEPARATOR_KIND:
            self.draw_separator(command)
        elif command.kind == SCROLLBAR_KIND:
            self.draw_scrollbar(command)

    def draw_surface(mut self, command: PaintCommand) raises:
        external_call["moxi_window_set_surface", NoneType](
            command.style.fill.red,
            command.style.fill.green,
            command.style.fill.blue,
            command.style.fill.alpha,
        )

    def draw_panel(mut self, command: PaintCommand) raises:
        var clip_enabled = 0
        if command.has_clip:
            clip_enabled = 1
        external_call["moxi_window_set_panel_at", NoneType](
            Int32(command.slot),
            command.bounds.x,
            command.bounds.y,
            command.bounds.width,
            command.bounds.height,
            command.style.fill.red,
            command.style.fill.green,
            command.style.fill.blue,
            command.style.fill.alpha,
            command.style.corner_radius,
            clip_enabled,
            command.clip_bounds.x,
            command.clip_bounds.y,
            command.clip_bounds.width,
            command.clip_bounds.height,
        )

    def draw_label(mut self, command: PaintCommand) raises:
        var text = command.text
        var c_text = text.as_c_string_span()
        var wrap_text = 0
        if command.wrap_text:
            wrap_text = 1
        external_call["moxi_window_set_label_at", NoneType](
            Int32(command.slot),
            c_text.ptr(),
            command.bounds.x,
            command.bounds.y,
            command.bounds.width,
            command.bounds.height,
            command.style.text.red,
            command.style.text.green,
            command.style.text.blue,
            command.style.text.alpha,
            command.style.font_size,
            wrap_text,
        )
        if command.style.fill.alpha > 0.0:
            var color = command.style.fill
            external_call["moxi_window_set_label_background", NoneType](
                Int32(command.slot), color.red, color.green, color.blue,
                color.alpha, command.style.corner_radius,
            )
        if command.badge_label:
            external_call["moxi_window_set_label_badge", NoneType](
                Int32(command.slot), Int32(1), BADGE_HORIZONTAL_PADDING,
            )

    def draw_native_widget(mut self, command: PaintCommand, kind: Int) raises:
        """Present a semantic collection widget through the AppKit bridge."""
        var text = command.text
        var c_text = text.as_c_string_span()
        var focused = 0
        var enabled = 0
        var selected = 0
        if command.focused:
            focused = 1
        if command.enabled:
            enabled = 1
        if command.checked or command.semantics.selected:
            selected = 1
        var expanded = 0
        if command.semantics.expanded:
            expanded = 1
        external_call["moxi_window_set_native_widget_at", NoneType](
            Int32(command.slot),
            Int32(kind),
            c_text.ptr(),
            command.bounds.x,
            command.bounds.y,
            command.bounds.width,
            command.bounds.height,
            command.style.fill.red,
            command.style.fill.green,
            command.style.fill.blue,
            command.style.fill.alpha,
            command.style.text.red,
            command.style.text.green,
            command.style.text.blue,
            command.style.text.alpha,
            command.style.corner_radius,
            command.style.font_size,
            focused,
            enabled,
            selected,
            expanded,
        )

    def draw_button(mut self, command: PaintCommand) raises:
        var text = command.text
        var c_text = text.as_c_string_span()
        var focused = 0
        var hovered = 0
        var pressed = 0
        var enabled = 0
        if command.focused:
            focused = 1
        if command.hovered:
            hovered = 1
        if command.pressed:
            pressed = 1
        if command.enabled:
            enabled = 1
        var wrap_text = 0
        if command.wrap_text:
            wrap_text = 1
        external_call["moxi_window_set_button_at", NoneType](
            Int32(command.slot),
            c_text.ptr(),
            command.bounds.x,
            command.bounds.y,
            command.bounds.width,
            command.bounds.height,
            command.style.fill.red,
            command.style.fill.green,
            command.style.fill.blue,
            command.style.fill.alpha,
            command.style.text.red,
            command.style.text.green,
            command.style.text.blue,
            command.style.text.alpha,
            command.style.corner_radius,
            command.style.font_size,
            wrap_text,
            focused,
            hovered,
            pressed,
            enabled,
        )
        if command.style.border_width > 0.0:
            var color = command.style.border
            external_call["moxi_window_set_button_border", NoneType](
                Int32(command.slot), color.red, color.green, color.blue,
                color.alpha, command.style.border_width,
            )

    def draw_text_input(mut self, command: PaintCommand) raises:
        var text = command.text
        var c_text = text.as_c_string_span()
        var composition = command.composition
        var c_composition = composition.as_c_string_span()
        var focused = 0
        if command.focused:
            focused = 1
        var wrap_text = 0
        if command.wrap_text:
            wrap_text = 1
        external_call["moxi_window_set_text_input_at", NoneType](
            Int32(command.slot),
            c_text.ptr(),
            command.bounds.x,
            command.bounds.y,
            command.bounds.width,
            command.bounds.height,
            command.style.fill.red,
            command.style.fill.green,
            command.style.fill.blue,
            command.style.fill.alpha,
            command.style.text.red,
            command.style.text.green,
            command.style.text.blue,
            command.style.text.alpha,
            command.style.corner_radius,
            command.style.font_size,
            wrap_text,
            focused,
            Int32(command.cursor),
            Int32(command.selection_start),
            Int32(command.selection_end),
            c_composition.ptr(),
            Int32(command.composition_selection_start),
            Int32(command.composition_selection_end),
        )

    def draw_checkbox(mut self, command: PaintCommand) raises:
        var text = command.text
        var c_text = text.as_c_string_span()
        var focused = 0
        var hovered = 0
        var pressed = 0
        var enabled = 0
        var checked = 0
        if command.focused:
            focused = 1
        if command.hovered:
            hovered = 1
        if command.pressed:
            pressed = 1
        if command.enabled:
            enabled = 1
        if command.checked:
            checked = 1
        external_call["moxi_window_set_checkbox_at", NoneType](
            Int32(command.slot),
            c_text.ptr(),
            command.bounds.x,
            command.bounds.y,
            command.bounds.width,
            command.bounds.height,
            command.style.fill.red,
            command.style.fill.green,
            command.style.fill.blue,
            command.style.fill.alpha,
            command.style.text.red,
            command.style.text.green,
            command.style.text.blue,
            command.style.text.alpha,
            command.style.corner_radius,
            command.style.font_size,
            focused,
            hovered,
            pressed,
            enabled,
            checked,
        )

    def draw_progress(mut self, command: PaintCommand) raises:
        var text = command.text
        var c_text = text.as_c_string_span()
        external_call["moxi_window_set_progress_at", NoneType](
            Int32(command.slot),
            c_text.ptr(),
            command.bounds.x,
            command.bounds.y,
            command.bounds.width,
            command.bounds.height,
            command.style.fill.red,
            command.style.fill.green,
            command.style.fill.blue,
            command.style.fill.alpha,
            command.style.text.red,
            command.style.text.green,
            command.style.text.blue,
            command.style.text.alpha,
            command.style.corner_radius,
            command.style.font_size,
            command.progress,
        )

    def draw_slider(mut self, command: PaintCommand) raises:
        """Render a labelled track and thumb through the AppKit shim."""
        var text = command.text
        var c_text = text.as_c_string_span()
        var focused = 0
        var hovered = 0
        var pressed = 0
        var enabled = 0
        if command.focused:
            focused = 1
        if command.hovered:
            hovered = 1
        if command.pressed:
            pressed = 1
        if command.enabled:
            enabled = 1
        external_call["moxi_window_set_slider_at", NoneType](
            Int32(command.slot),
            c_text.ptr(),
            command.bounds.x,
            command.bounds.y,
            command.bounds.width,
            command.bounds.height,
            command.style.fill.red,
            command.style.fill.green,
            command.style.fill.blue,
            command.style.fill.alpha,
            command.style.text.red,
            command.style.text.green,
            command.style.text.blue,
            command.style.text.alpha,
            command.style.corner_radius,
            command.style.font_size,
            command.progress,
            focused,
            hovered,
            pressed,
            enabled,
        )

    def draw_switch(mut self, command: PaintCommand) raises:
        """Render a native-style pill switch."""
        self.draw_toggle(command, False)

    def draw_radio(mut self, command: PaintCommand) raises:
        """Render a native-style radio option."""
        self.draw_toggle(command, True)

    def draw_toggle(mut self, command: PaintCommand, radio: Bool) raises:
        var text = command.text
        var c_text = text.as_c_string_span()
        var focused = 0
        var hovered = 0
        var pressed = 0
        var enabled = 0
        var checked = 0
        var is_radio = 0
        if command.focused:
            focused = 1
        if command.hovered:
            hovered = 1
        if command.pressed:
            pressed = 1
        if command.enabled:
            enabled = 1
        if command.checked:
            checked = 1
        if radio:
            is_radio = 1
        external_call["moxi_window_set_toggle_at", NoneType](
            Int32(command.slot),
            c_text.ptr(),
            command.bounds.x,
            command.bounds.y,
            command.bounds.width,
            command.bounds.height,
            command.style.fill.red,
            command.style.fill.green,
            command.style.fill.blue,
            command.style.fill.alpha,
            command.style.text.red,
            command.style.text.green,
            command.style.text.blue,
            command.style.text.alpha,
            command.style.corner_radius,
            command.style.font_size,
            focused,
            hovered,
            pressed,
            enabled,
            checked,
            is_radio,
        )

    def draw_image(mut self, command: PaintCommand) raises:
        """Render a resolved image with an accessible fallback label."""
        var text = command.text
        var c_text = text.as_c_string_span()
        external_call["moxi_window_set_image_at", NoneType](
            Int32(command.slot),
            Int32(command.resource_id),
            c_text.ptr(),
            command.bounds.x,
            command.bounds.y,
            command.bounds.width,
            command.bounds.height,
            command.style.fill.red,
            command.style.fill.green,
            command.style.fill.blue,
            command.style.fill.alpha,
            command.style.text.red,
            command.style.text.green,
            command.style.text.blue,
            command.style.text.alpha,
            command.style.corner_radius,
        )

    def draw_multiline_text(mut self, command: PaintCommand) raises:
        """Reuse the AppKit text-input surface with wrapping enabled."""
        self.draw_text_input(command)

    def draw_combo_box(mut self, command: PaintCommand) raises:
        """Present a popup-field affordance while retaining combo semantics."""
        self.draw_native_widget(command, NATIVE_WIDGET_COMBO_BOX)

    def draw_list(mut self, command: PaintCommand) raises:
        """Present list rows through the native collection slot."""
        self.draw_native_widget(command, NATIVE_WIDGET_LIST)

    def draw_table(mut self, command: PaintCommand) raises:
        """Present table grid affordances through the native collection slot."""
        self.draw_native_widget(command, NATIVE_WIDGET_TABLE)

    def draw_tree(mut self, command: PaintCommand) raises:
        """Present disclosure affordances through the native collection slot."""
        self.draw_native_widget(command, NATIVE_WIDGET_TREE)

    def draw_menu(mut self, command: PaintCommand) raises:
        """Present menu rows through the native collection slot."""
        self.draw_native_widget(command, NATIVE_WIDGET_MENU)

    def draw_dialog(mut self, command: PaintCommand) raises:
        """Present dialog chrome through the native widget bridge."""
        self.draw_native_widget(command, NATIVE_WIDGET_DIALOG)

    def draw_tabs(mut self, command: PaintCommand) raises:
        """Present tab chrome through the native widget bridge."""
        self.draw_native_widget(command, NATIVE_WIDGET_TABS)

    def draw_canvas(mut self, command: PaintCommand) raises:
        """Present a canvas host with native focus affordances."""
        if self.canvas_placeholders:
            self.draw_native_widget(command, NATIVE_WIDGET_CANVAS)

    def draw_separator(mut self, command: PaintCommand) raises:
        """Present a native separator instead of a filled panel."""
        self.draw_native_widget(command, NATIVE_WIDGET_SEPARATOR)

    def draw_scrollbar(mut self, command: PaintCommand) raises:
        """Submit a static portal track/thumb to the AppKit canvas."""
        var visible = 0
        if command.scrollbar_visible:
            visible = 1
        external_call["moxi_window_set_scrollbar_at", NoneType](
            Int32(command.slot),
            command.bounds.x,
            command.bounds.y,
            command.bounds.width,
            command.bounds.height,
            command.scrollbar_thumb.x,
            command.scrollbar_thumb.y,
            command.scrollbar_thumb.width,
            command.scrollbar_thumb.height,
            command.style.fill.red,
            command.style.fill.green,
            command.style.fill.blue,
            command.style.fill.alpha,
            command.style.text.red,
            command.style.text.green,
            command.style.text.blue,
            command.style.text.alpha,
            command.style.corner_radius,
            visible,
        )


struct NativeCanvasSceneRenderer[backend_kind: Int](SceneRenderer):
    """Draw a component-owned ``Scene`` into the active native canvas.

    The retained Moxi view tree still owns layout, hit testing, and
    accessibility.  This adapter only fills a canvas node declared by that
    component; it does not create a second widget surface.
    """

    var clip: Rect
    var clip_enabled: Bool
    var scene_clips: List[Rect]

    def __init__(out self):
        self.clip = Rect(0.0, 0.0, 0.0, 0.0)
        self.clip_enabled = False
        self.scene_clips = List[Rect]()

    def set_clip(mut self, bounds: Rect):
        """Restrict scene output to the component's declared canvas."""
        self.clip = bounds
        self.clip_enabled = bounds.width > 0.0 and bounds.height > 0.0

    def begin_scene(mut self) raises:
        comptime if Self.backend_kind == BACKEND_MACOS_APPKIT:
            self.scene_clips.clear()
            external_call["moxi_window_begin_scene_paint", NoneType]()
        else:
            external_call["moxi_window_begin_custom_paint", NoneType]()
        if self.clip_enabled:
            external_call["moxi_window_set_custom_clip", NoneType](
                self.clip.x,
                self.clip.y,
                self.clip.width,
                self.clip.height,
            )

    def draw_scene_command(mut self, command: SceneCommand) raises:
        comptime if Self.backend_kind == BACKEND_MACOS_APPKIT:
            if command.kind == SCENE_CLIP:
                var bounds = command.bounds
                if self.scene_clips:
                    bounds = bounds.intersection(self.scene_clips[len(self.scene_clips) - 1])
                elif self.clip_enabled:
                    bounds = bounds.intersection(self.clip)
                self.scene_clips.append(bounds)
                self._set_scene_clip(bounds)
                return
            if command.kind == SCENE_POP_CLIP:
                if self.scene_clips:
                    _ = self.scene_clips.pop()
                    self._set_scene_clip(self.scene_clips[len(self.scene_clips) - 1] if self.scene_clips else self.clip)
                return
            if self.scene_clips:
                var active_clip = self.scene_clips[len(self.scene_clips) - 1]
                if active_clip.width <= 0 or active_clip.height <= 0:
                    return
        self._append_scene_command(command)
        comptime if Self.backend_kind == BACKEND_MACOS_APPKIT:
            external_call["moxi_window_seal_custom_paint", NoneType]()

    def _set_scene_clip(self, bounds: Rect) raises:
        external_call["moxi_window_set_custom_clip", NoneType](bounds.x, bounds.y, bounds.width, bounds.height)

    def _append_scene_command(mut self, command: SceneCommand) raises:
        if command.kind == SCENE_RECT:
            external_call["moxi_window_add_custom_rect", NoneType](
                command.bounds.x,
                command.bounds.y,
                command.bounds.width,
                command.bounds.height,
                command.fill.red,
                command.fill.green,
                command.fill.blue,
                command.fill.alpha * command.opacity,
                command.stroke.red,
                command.stroke.green,
                command.stroke.blue,
                command.stroke.alpha * command.opacity,
                command.stroke_width,
            )
        elif command.kind == SCENE_ROUNDED_RECT:
            external_call["moxi_window_add_custom_rounded_rect", NoneType](
                command.bounds.x,
                command.bounds.y,
                command.bounds.width,
                command.bounds.height,
                command.fill.red,
                command.fill.green,
                command.fill.blue,
                command.fill.alpha * command.opacity,
                command.stroke.red,
                command.stroke.green,
                command.stroke.blue,
                command.stroke.alpha * command.opacity,
                command.stroke_width,
                command.corner_radius,
            )
        elif command.kind == SCENE_LINE:
            external_call["moxi_window_add_custom_line", NoneType](
                command.point_start.x,
                command.point_start.y,
                command.point_end.x,
                command.point_end.y,
                command.stroke.red,
                command.stroke.green,
                command.stroke.blue,
                command.stroke.alpha * command.opacity,
                command.stroke_width,
            )
        elif command.kind == SCENE_BITMAP:
            if not command.raster.is_empty():
                _ = external_call["moxi_window_add_custom_bitmap", Int32](
                    command.raster.pixels.unsafe_ptr(),
                    UInt(len(command.raster.pixels)),
                    Int32(command.raster.width),
                    Int32(command.raster.height),
                    command.bounds.x,
                    command.bounds.y,
                    command.bounds.width,
                    command.bounds.height,
                    command.opacity,
                )
        elif command.kind == SCENE_TEXT and command.has_text_style and command.text_style.family == LABEL_FONT:
            for pixel in label_ink(command.text, command.bounds.x, command.bounds.y):
                external_call["moxi_window_add_custom_rect", NoneType](
                    pixel.x, pixel.y, pixel.width, pixel.height,
                    command.fill.red, command.fill.green, command.fill.blue,
                    command.fill.alpha * command.opacity,
                    Float32(0), Float32(0), Float32(0), Float32(0), Float32(0),
                )
        elif command.kind == SCENE_TEXT:
            var text = command.text
            var c_text = text.as_c_string_span()
            comptime if Self.backend_kind == BACKEND_MACOS_APPKIT:
                if command.has_text_style and command.text_style.anchored:
                    var style = command.text_style
                    var family = style.family
                    var fallback = style.fallback
                    external_call["moxi_window_add_anchored_text", NoneType](
                        c_text.ptr(), command.bounds.x, command.bounds.y + command.bounds.height,
                        command.fill.red, command.fill.green, command.fill.blue,
                        command.fill.alpha * command.opacity, style.size,
                        family.as_c_string_span().ptr(), fallback.as_c_string_span().ptr(),
                        Int32(style.weight), Int32(style.italic), Int32(style.align),
                        Int32(style.baseline), Int32(style.direction),
                    )
                    return
            external_call["moxi_window_add_custom_text", NoneType](
                c_text.ptr(),
                command.bounds.x,
                command.bounds.y,
                command.bounds.width,
                command.bounds.height,
                command.fill.red,
                command.fill.green,
                command.fill.blue,
                command.fill.alpha * command.opacity,
                command.text_style.size if command.has_text_style else Float32(14.0),
            )

    def end_scene(mut self) raises:
        pass


struct NativeCanvasPainter[backend_kind: Int](SegmentCanvasPainter):
    """Native painter for a dense custom canvas owned by a Moxi component."""

    def __init__(out self):
        pass

    def begin(mut self, clip: Rect) raises:
        external_call["moxi_window_begin_custom_paint", NoneType]()
        external_call["moxi_window_set_custom_clip", NoneType](
            clip.x,
            clip.y,
            clip.width,
            clip.height,
        )

    def end(mut self) raises:
        pass

    def bitmap(mut self, raster: RasterImage, bounds: Rect) raises:
        """Snapshot a bounded straight-alpha RGBA surface for deferred drawing."""
        if raster.is_empty():
            return
        _ = external_call["moxi_window_add_custom_bitmap", Int32](
            raster.pixels.unsafe_ptr(),
            UInt(len(raster.pixels)),
            Int32(raster.width),
            Int32(raster.height),
            bounds.x,
            bounds.y,
            bounds.width,
            bounds.height,
            Float32(1.0),
        )

    def fill_rect(
        mut self,
        bounds: Rect,
        fill: Color,
        border: Color,
        border_width: Float32,
    ) raises:
        external_call["moxi_window_add_custom_rect", NoneType](
            bounds.x,
            bounds.y,
            bounds.width,
            bounds.height,
            fill.red,
            fill.green,
            fill.blue,
            fill.alpha,
            border.red,
            border.green,
            border.blue,
            border.alpha,
            border_width,
        )

    def line(
        mut self,
        start: Point,
        end: Point,
        color: Color,
        width: Float32,
    ) raises:
        external_call["moxi_window_add_custom_line", NoneType](
            start.x,
            start.y,
            end.x,
            end.y,
            color.red,
            color.green,
            color.blue,
            color.alpha,
            width,
        )

    def circle(
        mut self,
        center: Point,
        radius: Float32,
        fill: Color,
        stroke: Color,
        stroke_width: Float32,
    ) raises:
        external_call["moxi_window_add_custom_circle", NoneType](
            center.x,
            center.y,
            radius,
            fill.red,
            fill.green,
            fill.blue,
            fill.alpha,
            stroke.red,
            stroke.green,
            stroke.blue,
            stroke.alpha,
            stroke_width,
        )


struct NativeWindow[backend_kind: Int, invert_scroll_y: Bool = False](WindowBackend):
    """Owns the native window lifecycle without owning view state."""

    def __init__(out self):
        pass

    def supports_input_reset(self) -> Bool:
        return Self.backend_kind == BACKEND_MACOS_APPKIT

    def set_history(mut self, can_undo: Bool, can_redo: Bool) raises:
        external_call["moxi_window_set_history", NoneType](Int32(can_undo), Int32(can_redo))

    def reset_input(mut self) raises:
        comptime if Self.backend_kind == BACKEND_MACOS_APPKIT:
            external_call["moxi_window_reset_input", NoneType]()
        else:
            raise Error("Native input reset is currently supported on macOS only")

    def open(mut self, config: WindowConfig) raises:
        var title = config.title
        var c_title = title.as_c_string_span()
        external_call["moxi_window_open", NoneType](
            c_title.ptr(),
            config.width,
            config.height,
            config.min_width,
            config.min_height,
            config.max_width,
            config.max_height,
            1 if config.resizable else 0,
            1 if config.fullscreen else 0,
        )

    def run(mut self) raises:
        """Keep the standalone host responsive while discarding its input.

        Application runners consume events themselves. This lifecycle-only
        runner must also drain them so a queued event cannot starve the native
        pump or turn an event-driven wait into a busy loop.
        """
        while self.is_open():
            self.pump()
            if not self.is_open():
                break
            var event = self.poll_event()
            while event.kind != NONE_KIND:
                event = self.poll_event()
            if self.is_open():
                self.wait_for_work(-1)

    def pump(mut self) raises:
        external_call["moxi_window_pump", NoneType]()

    def is_open(self) raises -> Bool:
        return external_call["moxi_window_is_open", Int32]() != 0

    def host_capabilities(self) -> HostCapabilities:
        return HostCapabilities(Self.backend_kind)

    def publish_accessibility(mut self, snapshot: AccessibilitySnapshot) raises:
        publish_native_accessibility(snapshot)

    def present(mut self) raises:
        external_call["moxi_window_end_frame", NoneType]()

    def metrics(self) raises -> SurfaceMetrics:
        return SurfaceMetrics(self.size(), external_call["moxi_window_scale_factor", Float32]())

    def wait_for_work(mut self, timeout_seconds: Float32) raises:
        external_call["moxi_window_wait", NoneType](timeout_seconds)

    def close(mut self) raises:
        external_call["moxi_window_close", NoneType]()

    def event_queue_depth(self) raises -> Int:
        """Return queued native events waiting for the application loop."""
        return Int(external_call["moxi_window_event_queue_depth", Int32]())

    def dropped_event_count(self) raises -> Int:
        """Return native events dropped after the bounded queue filled."""
        return Int(external_call["moxi_window_event_dropped_count", Int32]())

    def command_overflow_count(self) raises -> Int:
        """Return native draw slots rejected in the current frame."""
        return Int(external_call["moxi_window_command_overflow_count", Int32]())

    def poll_click(mut self) raises -> Bool:
        return external_call["moxi_window_poll_click", Int32]() != 0

    def poll_event(mut self) raises -> Event:
        var kind = Int(external_call["moxi_window_poll_event", Int32]())
        if kind == CLICK_KIND:
            return Event(
                ClickEvent(
                    Point(
                        external_call["moxi_window_event_x", Float32](),
                        external_call["moxi_window_event_y", Float32](),
                    ),
                    Int(external_call["moxi_window_event_modifiers", Int32]()),
                )
            )
        elif (
            kind == POINTER_DOWN_KIND
            or kind == POINTER_UP_KIND
            or kind == POINTER_MOVE_KIND
            or kind == POINTER_CANCEL_KIND
        ):
            var pointer = PointerEvent(
                kind,
                Point(
                    external_call["moxi_window_event_x", Float32](),
                    external_call["moxi_window_event_y", Float32](),
                ),
            )
            pointer.set_modifiers(
                Int(external_call["moxi_window_event_modifiers", Int32]())
            )
            var routed = Event(pointer)
            comptime if Self.backend_kind == BACKEND_MACOS_APPKIT:
                if kind == POINTER_UP_KIND or kind == POINTER_DOWN_KIND:
                    routed.click_count = Int(external_call["moxi_window_event_click_count", Int32]())
            return routed^
        elif kind == DRAG_BEGIN_KIND or kind == DRAG_UPDATE_KIND or kind == DROP_KIND:
            var routed = Event(
                DragEvent(
                    kind,
                    Point(
                        external_call["moxi_window_event_x", Float32](),
                        external_call["moxi_window_event_y", Float32](),
                    ),
                )
            )
            comptime if Self.backend_kind == BACKEND_MACOS_APPKIT:
                routed.modifiers = Int(external_call["moxi_window_event_modifiers", Int32]())
            return routed^
        elif kind == KEY_DOWN_KIND:
            return Event(
                KeyEvent(
                    Int(external_call["moxi_window_event_key", Int32]()),
                    Int(external_call["moxi_window_event_modifiers", Int32]()),
                )
            )
        elif kind == TEXT_INPUT_KIND:
            var text_event = Event(
                TextInputEvent(
                    self.event_text(),
                    Int(external_call["moxi_window_event_selection_start", Int32]()),
                    Int(external_call["moxi_window_event_selection_end", Int32]()),
                )
            )
            text_event.set_target(
                Int(external_call["moxi_window_event_target", Int32]())
            )
            return text_event
        elif kind == COMPOSITION_UPDATE_KIND:
            var composition_event = Event(
                CompositionEvent(
                    self.event_text(),
                    Int(external_call["moxi_window_event_selection_start", Int32]()),
                    Int(external_call["moxi_window_event_selection_end", Int32]()),
                )
            )
            composition_event.set_target(
                Int(external_call["moxi_window_event_target", Int32]())
            )
            return composition_event
        elif kind == COMPOSITION_END_KIND:
            var composition_end = Event(CompositionEvent())
            composition_end.set_target(
                Int(external_call["moxi_window_event_target", Int32]())
            )
            return composition_end
        elif kind == SCROLL_KIND:
            # Each specialization normalizes its native scroll convention once.
            # Linux supplies canonical content offsets; AppKit reverses Y.
            var raw_scroll = Point(
                external_call["moxi_window_event_scroll_x", Float32](),
                external_call["moxi_window_event_scroll_y", Float32](),
            )
            return Event(
                ScrollEvent(
                    Point(
                        external_call["moxi_window_event_x", Float32](),
                        external_call["moxi_window_event_y", Float32](),
                    ),
                    Point(raw_scroll.x, -raw_scroll.y if Self.invert_scroll_y else raw_scroll.y),
                )
            )
        elif kind == WINDOW_RESIZED_KIND:
            return Event(ResizeEvent(self.size()))
        elif kind == FOCUS_KIND:
            return Event(FocusEvent(
                Int(external_call["moxi_window_event_target", Int32]()),
                external_call["moxi_window_event_key", Int32]() != 0,
            ))
        elif kind == ACTION_KIND:
            return Event(
                SemanticActionEvent(
                    Int(external_call["moxi_window_event_target", Int32]()),
                    Int(external_call["moxi_window_event_action", Int32]()),
                    self.event_text(),
                )
            )
        return Event()

    def event_text(self) -> String:
        """Read the current native event text through the codepoint ABI."""
        var text = String("")
        var index = 0
        while True:
            var codepoint = Int(
                external_call["moxi_window_event_codepoint_at", Int32](Int32(index))
            )
            if codepoint < 0:
                break
            text += chr(codepoint)
            index += 1
        return text

    def click_position(self) raises -> Point:
        return Point(
            external_call["moxi_window_click_x", Float32](),
            external_call["moxi_window_click_y", Float32](),
        )

    def size(self) raises -> Size:
        return Size(
            external_call["moxi_window_width", Float32](),
            external_call["moxi_window_height", Float32](),
        )
