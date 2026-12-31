"""Moxi's public package boundary."""

from .accessibility import (
    AccessibilitySnapshot,
    ROLE_BUTTON,
    ROLE_CHECKBOX,
    ROLE_CONTAINER,
    ROLE_LABEL,
    ROLE_NONE,
    ROLE_SPACER,
    ROLE_TEXT_INPUT,
    ROLE_PROGRESS_INDICATOR,
    ROLE_SLIDER,
    ROLE_SWITCH,
    ROLE_RADIO,
    ROLE_IMAGE,
    ROLE_TEXT_AREA,
    ROLE_COMBO_BOX,
    ROLE_LIST,
    ROLE_TABLE,
    ROLE_TREE,
    ROLE_MENU,
    ROLE_DIALOG,
    ROLE_TAB_GROUP,
    ROLE_CANVAS,
    ROLE_SEPARATOR,
    Semantics,
    ACTION_NONE,
    ACTION_PRESS,
    ACTION_INCREMENT,
    ACTION_DECREMENT,
    ACTION_SELECT,
    ACTION_EXPAND,
    ACTION_COLLAPSE,
)
from .geometry import Point, Rect, Size, Transform
from .history import HISTORY_REDO_ACTION, HISTORY_UNDO_ACTION, History, HistoryMode, HistoryOptions
from .auto_history import AutomaticHistory, dispatch_with_history, history_command
from .session_file import SessionFile, SessionState, SessionValue, session_decode, session_encode
from .content_layout import AxisSize, LayoutStyle, LayoutNode, LayoutTree
from .backend import (
    BACKEND_GPU,
    BACKEND_HEADLESS,
    BACKEND_LINUX,
    BACKEND_MACOS_APPKIT,
    BACKEND_WINDOWS,
    BACKEND_IOS,
    BACKEND_ANDROID,
    BACKEND_WEB,
    BackendCapabilities,
    HostCapabilities,
    RendererCapabilities,
    backend_capabilities,
)
from .event import (
    CLICK_KIND,
    COMPOSITION_END_KIND,
    COMPOSITION_UPDATE_KIND,
    FRAME_TICK_KIND,
    KEY_BACKSPACE,
    KEY_A,
    KEY_C,
    KEY_DELETE,
    KEY_DOWN,
    KEY_END,
    KEY_ENTER,
    KEY_ESCAPE,
    KEY_HOME,
    KEY_LEFT,
    KEY_RIGHT,
    KEY_SPACE,
    KEY_TAB,
    KEY_V,
    KEY_X,
    KEY_Y,
    KEY_Z,
    KEY_UP,
    POINTER_MOVE_KIND,
    POINTER_UP_KIND,
    SCROLL_KIND,
    DRAG_BEGIN_KIND,
    DRAG_UPDATE_KIND,
    DROP_KIND,
    TASK_RESULT_KIND,
    TOUCH_BEGIN_KIND,
    TOUCH_UPDATE_KIND,
    TOUCH_END_KIND,
    POINTER_CANCEL_KIND,
    ACTION_KIND,
    FOCUS_KIND,
    KEY_DOWN_KIND,
    MOD_COMMAND,
    MOD_CONTROL,
    MOD_OPTION,
    MOD_SHIFT,
    NONE_KIND,
    NO_ACTION,
    POINTER_DOWN_KIND,
    TEXT_INPUT_KIND,
    WINDOW_RESIZED_KIND,
    ClickEvent,
    CompositionEvent,
    Event,
    FrameEvent,
    KeyEvent,
    PointerEvent,
    TouchEvent,
    ResizeEvent,
    ScrollEvent,
    TaskEvent,
    DragEvent,
    ActionEvent,
    SemanticActionEvent,
    FocusEvent,
    TextInputEvent,
)
from .component import Component, ComponentSlot, KeyedSubtreeDescriptor
from .clipboard import ClipboardBackend, MemoryClipboard
from .capability_types import (
    CALLER_AGENT,
    CALLER_SYSTEM,
    CALLER_UI,
    CAPABILITY_BUSY,
    CAPABILITY_DISABLED,
    CAPABILITY_EXECUTOR_REQUIRED,
    CAPABILITY_HANDLER_MISMATCH,
    CAPABILITY_HANDLER_NOT_REGISTERED,
    CAPABILITY_INVALID,
    CAPABILITY_NOT_FOUND,
    CAPABILITY_OK,
    CAPABILITY_QUEUE_FULL,
    CAPABILITY_REQUIRES_APPROVAL,
    CAPABILITY_SCHEMA_INVALID,
    CAPABILITY_UNAVAILABLE,
    CapabilityApproval,
    CapabilityDescriptor,
    CapabilityInvocation,
    CapabilityResult,
    SIDE_EFFECT_DESTRUCTIVE,
    SIDE_EFFECT_LOCAL,
    SIDE_EFFECT_NETWORK,
    SIDE_EFFECT_NONE,
)
from .capability_bus import CapabilityBus, CapabilityHandler
from .conversation import ChatMessage, ConversationContext
from .controls_basic import (
    ButtonControl,
    CheckboxControl,
    ImageControl,
    LabelControl,
    CanvasControl,
    SeparatorControl,
    ProgressControl,
    RadioControl,
    SliderControl,
    SwitchControl,
)
from .controls_text import (
    MultilineTextControl,
    TextInputControl,
    TextInputState,
    MultilineTextState,
)
from .controls_collection import (
    ComboBoxControl,
    ListControl,
    TableControl,
    TreeControl,
    MenuControl,
    DialogControl,
    TabsControl,
)
from .controls_state import (
    SliderState,
    ToggleState,
    RadioGroupState,
)
from .control_state import (
    CanvasState,
    ComboBoxState,
    DialogState,
    ListState,
    MenuState,
    SelectionState,
    TableState,
    TabsState,
    TreeState,
)
from .collection_state import (
    COLLECTION_NONE,
    COLLECTION_SINGLE,
    COLLECTION_MULTIPLE,
    COLUMN_SORT_NONE,
    COLUMN_SORT_ASCENDING,
    COLUMN_SORT_DESCENDING,
    CollectionColumn,
    CollectionSelection,
    ReorderResult,
    TreeCollectionState,
    TreeNodeRecord,
)
from .scrollbar import (
    SCROLLBAR_VERTICAL,
    SCROLLBAR_HORIZONTAL,
    SCROLLBAR_HIT_NONE,
    SCROLLBAR_HIT_THUMB,
    SCROLLBAR_HIT_TRACK,
    SCROLLBAR_NO_COMMAND,
    SCROLLBAR_STEP_BACKWARD,
    SCROLLBAR_STEP_FORWARD,
    SCROLLBAR_PAGE_BACKWARD,
    SCROLLBAR_PAGE_FORWARD,
    SCROLLBAR_HOME,
    SCROLLBAR_END,
    ScrollbarGeometry,
    ScrollbarState,
)
from .popup import (
    POPUP_NONE,
    POPUP_COMBO,
    POPUP_MENU,
    POPUP_CONTEXT_MENU,
    POPUP_DIALOG,
    POPUP_PLACE_BELOW,
    POPUP_PLACE_ABOVE,
    POPUP_PLACE_RIGHT,
    POPUP_PLACE_LEFT,
    POPUP_NO_ACTION,
    PopupEntry,
    PopupLayerState,
    place_popup,
)
from .reorder import (
    REORDER_IDLE,
    REORDER_ARMED,
    REORDER_DRAGGING,
    REORDER_CANCELLED,
    REORDER_DROPPED,
    REORDER_NO_INDEX,
    ReorderInteraction,
)
from .app_runtime import App
from .layout import (
    ALIGN_CENTER,
    ALIGN_END,
    ALIGN_START,
    ALIGN_STRETCH,
    COLUMN_AXIS,
    JUSTIFY_CENTER,
    JUSTIFY_END,
    JUSTIFY_SPACE_BETWEEN,
    JUSTIFY_START,
    ROW_AXIS,
    ColumnLayout,
    RowLayout,
    LAYOUT_GRID,
    LAYOUT_LINEAR,
    LAYOUT_PORTAL,
    LAYOUT_SPLIT,
    LAYOUT_STACK,
)
from .layout_primitives import (
    GridCell,
    ScrollState,
    VirtualRange,
    VirtualListState,
    VirtualRecycleItem,
    VirtualRecycler,
    clamp_fraction,
    grid_cell,
    split_extent,
    variable_visible_range,
    visible_range,
)
from .measure import TextMeasurement, measure_text, measure_text_wrapped
from .text_layout import (
    TEXT_DIRECTION_LTR,
    TEXT_DIRECTION_RTL,
    TEXT_DIRECTION_AUTO,
    TEXT_LAYOUT_ESTIMATE,
    TEXT_LAYOUT_NATIVE,
    TEXT_LAYOUT_PORTABLE,
    RichText,
    TextLayoutRequest,
    TextLayoutResult,
    TextSpan,
    layout_rich_text,
    layout_text,
)
from .text_shaping import (
    SHAPER_NATIVE,
    SHAPER_PORTABLE_ESTIMATE,
    SCRIPT_ARABIC_HEBREW,
    SCRIPT_CJK,
    SCRIPT_COMMON,
    SCRIPT_CYRILLIC,
    SCRIPT_DEVANAGARI,
    SCRIPT_EMOJI,
    SCRIPT_LATIN,
    PortableTextShaper,
    ShapedGlyph,
    ShapedRun,
    ShapedText,
    TextShaper,
    fallback_font_id,
    script_id,
    shape_text,
)
from .text_boundary import (
    clamp_text_boundary,
    codepoint_at,
    is_combining_mark,
    is_emoji_modifier,
    is_extend,
    is_regional_indicator,
    is_variation_selector,
    next_text_boundary,
    previous_text_boundary,
)
from .reactivity import (
    ActionMessage,
    ActionQueue,
    MemoKey,
    StateScope,
    StateVersion,
    StringLens,
    StringMemo,
)
from .tasks import (
    TASK_CANCELLED,
    TASK_COMPLETED,
    TASK_FAILED,
    TASK_PENDING,
    TASK_TIMED_OUT,
    TaskHandle,
    TaskRecord,
    TaskResult,
    TaskScheduler,
    RequestHandle,
    RequestResult,
    RequestScopeHandle,
    RequestScheduler,
)
from .resources import (
    RESOURCE_DATA,
    RESOURCE_FONT,
    RESOURCE_IMAGE,
    RESOURCE_NONE,
    ImageResource,
    FontResource,
    ResourceHandle,
    ResourceResolver,
    ResourceStore,
)
from .natural import Natural
from .raster import RasterImage
from .scene import (
    SCENE_BITMAP,
    SCENE_CLIP,
    SCENE_IMAGE,
    SCENE_LINE,
    SCENE_POP_CLIP,
    SCENE_POP_LAYER,
    SCENE_PUSH_LAYER,
    SCENE_RECT,
    SCENE_ROUNDED_RECT,
    SCENE_TEXT,
    SCENE_PATH,
    SCENE_LINEAR_GRADIENT,
    SCENE_TRANSFORM,
    SCENE_RESET_TRANSFORM,
    Scene,
    SceneCommand,
    SceneRenderer,
    SceneRecorder,
)
from .scene_path import (
    SCENE_PATH_CLOSE,
    SCENE_PATH_CUBIC_TO,
    SCENE_PATH_LINE_TO,
    SCENE_PATH_MOVE_TO,
    SCENE_PATH_QUAD_TO,
    ScenePath,
    ScenePathStorage,
    ScenePathCommand,
)
from .scene_text import (
    TEXT_ALIGN_CENTER,
    TEXT_ALIGN_END,
    TEXT_ALIGN_START,
    TEXT_BASELINE_ALPHABETIC,
    TEXT_BASELINE_HANGING,
    TEXT_BASELINE_MIDDLE,
    SCENE_TEXT_DIRECTION_AUTO,
    SCENE_TEXT_DIRECTION_LTR,
    SCENE_TEXT_DIRECTION_RTL,
    SceneTextStyle,
)
from .software import SoftwareSceneRenderer
from .canvas_renderer import (
    CANVAS_RENDER_OK,
    CANVAS_RENDER_UNBALANCED_CLIP,
    CANVAS_RENDER_UNBALANCED_LAYER,
    CANVAS_RENDER_INVALID_BOUNDS,
    CANVAS_RENDER_INVALID_STROKE,
    CanvasSceneRenderer,
)
from .invalidation import (
    INVALIDATE_ACCESSIBILITY,
    INVALIDATE_ALL,
    INVALIDATE_CONTENT,
    INVALIDATE_LAYOUT,
    INVALIDATE_NONE,
    INVALIDATE_STRUCTURE,
    Invalidation,
)
from .animation import (
    EASE_IN,
    EASE_IN_OUT,
    EASE_LINEAR,
    EASE_OUT,
    Animation,
    eased_progress,
)
from .paint import PANEL_KIND, SURFACE_KIND, PaintCommand, PaintCommands, Renderer, scene_from_paint
from .column_runtime import ColumnRuntime
from .legacy_runtime import Runtime
from .widget import Widget
from .style import (
    Color,
    Panel,
    Style,
    Theme,
    ThemeOverride,
    default_button_style,
    default_checkbox_style,
    default_label_style,
    default_panel_style,
    default_progress_style,
    default_surface_style,
    default_text_input_style,
    default_image_style,
    default_multiline_style,
    default_radio_style,
    default_slider_style,
    default_switch_style,
)
from .tokens import (
    ColorTokens,
    RadiusTokens,
    SpacingTokens,
    ThemeTokens,
    TypographyTokens,
    dark_tokens,
    light_tokens,
    zinc_tokens,
    emerald_tokens,
    theme_from_tokens,
    dark_theme,
    light_theme,
    zinc_theme,
    emerald_theme,
)
from .recipes import (
    primary_button,
    secondary_button,
    destructive_button,
    outline_button,
    ghost_button,
    badge,
    card_panel,
)
from .view_node import (
    BUTTON_KIND,
    CHECKBOX_KIND,
    LABEL_KIND,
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
    ROOT_SCROLL_ID,
    PROGRESS_KIND,
    SPACER_KIND,
    CONTAINER_KIND,
    TEXT_INPUT_VIEW_KIND,
    RecipeRole,
    ViewNode,
)
from .view_leaf import Button, Label
from .column_view import ColumnView, make_row
from .testing import TestRenderer, TestWindow, test_check
from .window import WindowBackend, WindowConfig
from .windowing import WindowId, WindowManager, WindowState
from .platform import PlatformSurface, PlatformTarget, SurfaceConfig
from .platform_adapters import (
    ContractBackend,
    PlatformAdapter,
    android_backend,
    headless_backend,
    ios_backend,
    web_backend,
)
from .host_contract import (
    HOST_NATIVE,
    HOST_PORTABLE_BRIDGE,
    HostContract,
    host_contract,
)
from .native_widgets import (
    NativeWidgetDescriptor,
    NativeWidgetRegistry,
    NATIVE_WIDGET_LABEL,
    NATIVE_WIDGET_BUTTON,
    NATIVE_WIDGET_TEXT_INPUT,
    NATIVE_WIDGET_CHECKBOX,
    NATIVE_WIDGET_SLIDER,
    NATIVE_WIDGET_SWITCH,
    NATIVE_WIDGET_RADIO,
    NATIVE_WIDGET_IMAGE,
    NATIVE_WIDGET_TEXT_AREA,
    NATIVE_WIDGET_COMBO_BOX,
    NATIVE_WIDGET_LIST,
    NATIVE_WIDGET_TABLE,
    NATIVE_WIDGET_TREE,
    NATIVE_WIDGET_MENU,
    NATIVE_WIDGET_DIALOG,
    NATIVE_WIDGET_TABS,
    NATIVE_WIDGET_SEPARATOR,
    NATIVE_WIDGET_CANVAS,
    NATIVE_WIDGET_CUSTOM,
    native_widget_kind,
)
from .targets import AndroidBackend, IOSBackend, WebBackend
from .performance import (
    FRAME_BUDGET_60_HZ_MS,
    FRAME_BUDGET_120_HZ_MS,
    PerformanceCounters,
    PerformanceReport,
)
from .execution import (
    DependencyEdge,
    ExecutionWorkCounters,
    KeyedSubtreeSchedule,
    KeyedChildExecutor,
    KeyedSubtreeExecutor,
    LocalizedExecution,
    TypedSubtreeExecutor,
)
from .plot_selection import PlotSelection, selection_from_keys
from .plot_render import (
    PLOT_RENDER_LINES,
    PLOT_RENDER_INSTANCES,
    PLOT_RENDER_LINE_STRIDE,
    PLOT_RENDER_INSTANCE_STRIDE,
    PlotRenderBatch,
    PlotRenderLine,
    PlotRenderInstance,
    PlotRenderPacket,
)
from .virtual_view import VirtualItemBuilder, VirtualizedList
from .svg import SvgSceneRenderer
from .coretext import MacOSTextShaper
from .harfbuzz import HarfBuzzTextShaper
from .font_collection import FontCollection, MissingFontPolicy, FontTextStatus, HarfBuzzParagraph
from .metal import MacOSMetalCanvasPainter, MacOSMetalRenderer, MacOSMetalWindow


def moxi_version() -> String:
    """Return the package version embedded in this release."""
    return "0.6.0"

from .frame import SurfaceMetrics, FrameResource, FramePacket, FrameHost, FrameRenderer, submit_frame
from .event_replay import EventReplay, event_to_json, event_from_json, event_replay_from_json

from .not_implemented import NotImplemented
