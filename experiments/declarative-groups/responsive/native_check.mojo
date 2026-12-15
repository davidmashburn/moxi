"""Observe actual NSTextView state through AppKit and the Moxi native loop."""
from std.ffi import external_call
from std.sys import argv
from std.os import getenv
from moxi import App, Rect, WindowConfig
from moxi.macos import MacOSWindow, MacOSRenderer
from workspace import ResponsiveWorkspace, PRIMARY_SCOPE, DUPLICATE_SCOPE, MOVE_LABEL, DUPLICATE_ACTION_LABEL, SWITCH_LABEL
from check import require, id_for


def semantic_key_requested() -> Bool:
    return getenv("MOXI_RESPONSIVE_SEMANTIC_KEY", "") != ""


def drain(mut app: App[ResponsiveWorkspace], mut window: MacOSWindow) raises:
    while window.event_queue_depth() > 0:
        _ = app.dispatch(window.poll_event())


def render(mut app: App[ResponsiveWorkspace], mut renderer: MacOSRenderer) raises:
    if semantic_key_requested():
        # Bounded comparison with the host hook already used by Moxi's
        # NativeFrameRenderer. The baseline deliberately uses plain App.render.
        external_call["moxi_window_text_editor_key", NoneType](Int32(app.focus_id()))
    app.render(renderer)


def native_press(mut app: App[ResponsiveWorkspace], mut window: MacOSWindow, mut renderer: MacOSRenderer, label: String) raises:
    require(external_call["moxi_probe_press", Int32](Int32(id_for(app, label))) != 0, "native action callback rejected")
    drain(app, window)
    render(app, renderer)


def capture(filename: String) raises:
    var args = argv()
    if len(args) == 1:
        return
    var prefix = "keyed-" if semantic_key_requested() else ""
    var path = args[1] + "/" + prefix + filename
    var c_path = path.as_c_string_span()
    require(external_call["moxi_replay_capture", Int32](c_path.ptr()) != 0, "native screenshot failed")


def main() raises:
    var keyed = semantic_key_requested()
    print("MODE", "existing semantic-key hook" if keyed else "plain MacOSRenderer baseline")
    var window = MacOSWindow()
    var renderer = MacOSRenderer()
    window.open(WindowConfig("Moxi responsive workspace native check", 1040, 610))
    var size = window.size()
    var app = App(ResponsiveWorkspace(), Rect(0, 0, size.width, size.height))
    drain(app, window)
    render(app, renderer)
    var primary = app.component.editor_id(PRIMARY_SCOPE)
    external_call["moxi_probe_focus", NoneType](Int32(primary))
    drain(app, window)
    render(app, renderer)
    require(app.focus_id() == primary and external_call["moxi_probe_editor_has_focus", Int32]() != 0, "native editor focus not established")
    var identity = external_call["moxi_probe_editor_identity", UInt64]()
    require(identity != 0, "actual native text editor missing")
    external_call["moxi_probe_editor_select", NoneType](Int32(1), Int32(4))
    capture("native-wide.png")
    external_call["moxi_replay_resize", NoneType](Float32(480), Float32(610))
    drain(app, window)
    render(app, renderer)
    require(app.root_bounds.width == 480 and app.component.editor_id(PRIMARY_SCOPE) == primary, "actual resize did not reach responsive layout")
    require(external_call["moxi_probe_editor_identity", UInt64]() == identity and external_call["moxi_probe_selection_start", Int32]() == 1 and external_call["moxi_probe_selection_length", Int32]() == 4, "native selection or field identity changed across resize")
    capture("native-narrow-detail.png")
    print("PASS native AppKit resize preserves focused field identity and native selection")

    external_call["moxi_replay_resize", NoneType](Float32(1040), Float32(610))
    drain(app, window)
    render(app, renderer)
    native_press(app, window, renderer, MOVE_LABEL)
    require(app.focus_id() == primary and external_call["moxi_probe_selection_start", Int32]() == 1 and external_call["moxi_probe_selection_length", Int32]() == 4, "native reparent changed focus/selection")
    if not keyed:
        capture("native-moved.png")
    print("PASS native accessibility Move editor action preserves field selection")

    var marked_text = String("かな")
    external_call["moxi_probe_editor_mark", NoneType](marked_text.as_c_string_span().ptr())
    require(external_call["moxi_probe_editor_has_marked", Int32]() != 0, "actual AppKit marked text was not established")
    drain(app, window)
    render(app, renderer)
    print("OBSERVED native marked text after dispatch/render:", external_call["moxi_probe_editor_has_marked", Int32](), "model:", app.component.host.root.atlas)
    native_press(app, window, renderer, MOVE_LABEL)
    require(app.focus_id() == primary and external_call["moxi_probe_editor_has_marked", Int32]() != 0, "native reparent lost active marked text")
    print("PASS native accessibility reparent keeps AppKit marked text on the same Moxi editor")
    external_call["moxi_replay_resize", NoneType](Float32(480), Float32(610))
    drain(app, window)
    render(app, renderer)
    print("OBSERVED native marked text after narrow resize:", external_call["moxi_probe_editor_has_marked", Int32]())
    capture("native-marked.png")

    native_press(app, window, renderer, DUPLICATE_ACTION_LABEL)
    var duplicate = app.component.editor_id(DUPLICATE_SCOPE)
    require(duplicate != primary and duplicate >= 0, "native duplicate did not get a separate Moxi identity")
    external_call["moxi_probe_focus", NoneType](Int32(duplicate))
    drain(app, window)
    render(app, renderer)
    require(app.focus_id() == duplicate, "duplicate focus callback failed")
    print("OBSERVED duplicate focus reuses native field:", external_call["moxi_probe_editor_identity", UInt64]() == identity, "native marked text:", external_call["moxi_probe_editor_has_marked", Int32](), "Moxi marked text:", app.component.host.ui.controls[app.component.host.ui.index(duplicate)].editor.composition)
    if keyed:
        require(external_call["moxi_probe_editor_has_marked", Int32]() == 0, "semantic-key comparison leaked marked text into duplicate")
        print("PASS existing semantic-key hook cancels native marked text when duplicate takes focus")
    else:
        require(external_call["moxi_probe_editor_has_marked", Int32]() != 0, "baseline native marked-text characterization changed")
        print("LIMIT baseline carries AppKit marked text into a distinct Moxi editor")
    capture("native-duplicate.png")
    native_press(app, window, renderer, SWITCH_LABEL)
    require(app.focus_id() == id_for(app, SWITCH_LABEL), "native hide did not fall back to Switch pane")
    require(external_call["moxi_probe_editor_has_focus", Int32]() == 0, "native hidden field retained input focus")
    capture("native-narrow-master.png")
    print("PASS native hide focuses Switch pane and removes input focus from the field editor")
    native_press(app, window, renderer, SWITCH_LABEL)
    print("OBSERVED after hide/show Moxi focus: Switch pane", app.focus_id(), "native editor focused:", external_call["moxi_probe_editor_has_focus", Int32]())
    external_call["moxi_probe_focus", NoneType](Int32(primary))
    drain(app, window)
    render(app, renderer)
    var committed_text = String("Native: committed text.")
    external_call["moxi_probe_editor_commit", NoneType](committed_text.as_c_string_span().ptr())
    drain(app, window)
    render(app, renderer)
    require(app.component.host.root.atlas == "Native: committed text.", "native committed text did not reach model")
    require(app.component.host.ui.controls[app.component.host.ui.index(duplicate)].editor.text == "Native: committed text.", "native committed text did not synchronize duplicate")
    print("PASS AppKit committed text reaches the shared model and duplicate through the native event queue")
    print("LIMIT native field editing and Moxi transient state are separate; candidate UI and physical IME switching were not exercised")
    external_call["moxi_window_close", NoneType]()
