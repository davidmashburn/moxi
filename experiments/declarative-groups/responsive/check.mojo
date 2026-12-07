"""Exercise the production App, HandlerHost, text events, and layout paths."""
from std.sys import argv
from moxi import (
    App, Rect, Event, ActionEvent, ACTION_PRESS, FocusEvent, TextInputEvent,
    KeyEvent, CompositionEvent, KEY_A, KEY_HOME, KEY_RIGHT, MOD_COMMAND,
    MOD_SHIFT, SvgSceneRenderer, scene_from_paint,
)
from workspace import (
    ResponsiveWorkspace, PRIMARY_SCOPE, DUPLICATE_SCOPE, SWITCH_LABEL,
    MOVE_LABEL, DUPLICATE_ACTION_LABEL, ATLAS_LABEL, BEACON_LABEL,
    MASTER_ID, DETAIL_ID, deliver_visible,
)


def require(condition: Bool, message: String) raises:
    if not condition:
        raise Error(message)


def id_for(app: App[ResponsiveWorkspace], label: String) raises -> Int:
    for i in range(app.view.child_count()):
        if app.view.child(i).text == label:
            return app.view.child(i).id
    raise Error("Missing visible control: " + label)


def press(mut app: App[ResponsiveWorkspace], label: String) raises:
    var event = Event(ActionEvent(ACTION_PRESS))
    event.set_target(id_for(app, label))
    require(app.dispatch(event), "action rejected: " + label)


def focus(mut app: App[ResponsiveWorkspace], target: Int) raises:
    _ = app.dispatch(Event(FocusEvent(target)))
    require(app.focus_id() == target, "focus did not reach editor")


def key(mut app: App[ResponsiveWorkspace], target: Int, key: Int, modifiers: Int = 0) raises:
    var event = Event(KeyEvent(key, modifiers))
    event.set_target(target)
    require(app.dispatch(event), "key rejected")


def text_event(target: Int, text: String) -> Event:
    var event = Event(TextInputEvent(text))
    event.set_target(target)
    return event


def marked(mut app: App[ResponsiveWorkspace], target: Int, text: String) raises:
    var event = Event(CompositionEvent(text, 0, 1))
    event.set_target(target)
    require(app.dispatch(event), "composition event rejected")


def selected_prefix(mut app: App[ResponsiveWorkspace], target: Int) raises:
    key(app, target, KEY_HOME)
    for _ in range(5):
        key(app, target, KEY_RIGHT, MOD_SHIFT)


def snapshot(mut app: App[ResponsiveWorkspace], filename: String) raises:
    var args = argv()
    if len(args) == 1:
        return
    var renderer = SvgSceneRenderer(Int(app.root_bounds.width), Int(app.root_bounds.height))
    renderer.render_scene(scene_from_paint(app.paint()))
    with open(args[1] + "/" + filename, "w") as output:
        output.write(renderer.markup())


def main() raises:
    var app = App(ResponsiveWorkspace(), Rect(0, 0, 1040, 610))
    var primary = app.component.editor_id(PRIMARY_SCOPE)
    var editor_index = app.component.host.ui.index(primary)
    require(primary >= 0, "primary editor was not declared")
    require(app.view.bounds_for(MASTER_ID).x + app.view.bounds_for(MASTER_ID).width <= app.view.bounds_for(DETAIL_ID).x, "wide panes overlap")
    require(app.view.bounds_for(primary).x >= app.view.bounds_for(DETAIL_ID).x, "primary not in wide detail")
    focus(app, primary)
    key(app, primary, KEY_A, MOD_COMMAND)
    require(app.dispatch(text_event(primary, "alpha beta")), "text insert rejected")
    selected_prefix(app, primary)
    marked(app, primary, "かな")
    var before = app.component.host.ui.controls[editor_index].editor
    require(before.selected_text() == "alpha", "selection fixture not established through keys")
    require(before.composition == "かな", "marked text fixture missing")
    snapshot(app, "wide.svg")

    _ = app.resize(Rect(0, 0, 480, 610))
    var after = app.component.host.ui.controls[editor_index].editor
    require(app.component.editor_id(PRIMARY_SCOPE) == primary and app.focus_id() == primary, "responsive move changed editor/focus")
    require(after.text == before.text and after.cursor == before.cursor and after.anchor == before.anchor, "responsive move changed text/selection")
    require(after.composition == before.composition and after.composition_selection_start == before.composition_selection_start and after.composition_selection_end == before.composition_selection_end, "responsive move changed marked text")
    require(app.view.bounds_for(primary).width > 350, "narrow detail did not receive pane width")
    snapshot(app, "narrow-detail.svg")
    print("PASS wide -> narrow detail retains ID, focus, text, selection and marked text")

    _ = app.resize(Rect(0, 0, 1040, 610))
    press(app, MOVE_LABEL)
    after = app.component.host.ui.controls[editor_index].editor
    require(app.view.bounds_for(primary).x < app.view.bounds_for(DETAIL_ID).x, "move did not reparent editor into master")
    require(app.focus_id() == primary and after.selected_text() == "alpha" and after.composition == "かな", "reparent changed transient state")
    press(app, DUPLICATE_ACTION_LABEL)
    var duplicate = app.component.editor_id(DUPLICATE_SCOPE)
    var duplicate_index = app.component.host.ui.index(duplicate)
    var second = app.component.host.ui.controls[duplicate_index].editor
    require(duplicate >= 0 and duplicate != primary, "duplicate reused primary identity")
    require(second.text == before.text and second.selected_text() == "" and second.composition == "", "duplicate inherited transient state")
    require(app.focus_id() == primary, "duplication stole focus")
    snapshot(app, "moved-and-duplicated.svg")
    print("PASS explicit reparent preserves active editor; duplicate shares text with fresh transient state")

    focus(app, duplicate)
    require(app.component.host.ui.controls[editor_index].editor.composition == "", "blur did not end primary marked text")
    selected_prefix(app, duplicate)
    marked(app, duplicate, "かな")
    require(app.component.host.ui.controls[editor_index].editor.composition == "", "marked text leaked between duplicates")
    require(app.dispatch(text_event(duplicate, "BETA")), "duplicate edit rejected")
    require(app.component.host.root.atlas == "BETA beta", "duplicate edit missed shared draft")
    require(app.component.host.ui.controls[editor_index].editor.text == "BETA beta", "primary did not reconcile shared text")
    require(app.component.host.ui.controls[editor_index].editor.selected_text() == "", "shared text replacement retained stale selection")
    var stale = app.component.host.queue(text_event(duplicate, "stale"))
    press(app, DUPLICATE_ACTION_LABEL)
    require(app.focus_id() == id_for(app, SWITCH_LABEL), "removed focused duplicate did not fall back to navigation")
    require(not deliver_visible(app, stale), "removed duplicate accepted delayed input")
    press(app, DUPLICATE_ACTION_LABEL)
    require(app.component.editor_id(DUPLICATE_SCOPE) != duplicate, "remounted duplicate recycled its identity")
    require(app.component.host.root.atlas == "BETA beta", "stale input changed draft")
    print("PASS duplicate edits synchronize text; blur ends composition; removal rejects delayed input")

    # Declarations stay mounted when their presentation is hidden. App drops
    # focus; retained marked text is characterized, not called an OS IME session.
    focus(app, primary)
    selected_prefix(app, primary)
    marked(app, primary, "かな")
    var hidden_packet = app.component.host.queue(text_event(primary, "hidden"))
    _ = app.resize(Rect(0, 0, 480, 610))
    press(app, SWITCH_LABEL)
    require(app.focus_id() == id_for(app, SWITCH_LABEL), "hidden editor did not fall back to navigation")
    require(not deliver_visible(app, hidden_packet), "hidden editor accepted delayed input")
    require(app.component.host.ui.controls[editor_index].editor.composition == "かな", "hidden retained composition policy changed")
    snapshot(app, "narrow-master.svg")
    press(app, SWITCH_LABEL)
    require(app.component.editor_id(PRIMARY_SCOPE) == primary and app.focus_id() == id_for(app, SWITCH_LABEL), "showing retained editor recreated it or restored focus implicitly")
    require(app.component.host.ui.controls[editor_index].editor.selected_text() == "BETA ", "hidden presentation lost selection")
    require(app.component.host.ui.controls[editor_index].editor.composition == "かな", "headless hide/show dropped retained marked text")
    focus(app, primary)
    require(app.dispatch(text_event(primary, "仮名")), "IME commit rejected")
    require(app.component.host.root.atlas == "仮名beta", "marked text commit did not replace selection")
    require(app.component.host.ui.controls[editor_index].editor.composition == "", "IME commit did not clear marked text")
    print("PASS narrow switching retains text/selection, drops focus and rejects hidden queued input")
    print("LIMIT headless hide/show retains marked text without restoring an OS IME session")

    press(app, SWITCH_LABEL)
    press(app, BEACON_LABEL)
    var beacon_editor = app.component.editor_id(PRIMARY_SCOPE)
    require(beacon_editor != primary, "document replacement reused editor identity")
    require(not deliver_visible(app, hidden_packet), "old document accepted delayed edit")
    press(app, SWITCH_LABEL)
    press(app, ATLAS_LABEL)
    require(app.component.host.root.atlas == "仮名beta", "document switch lost draft text")
    require(app.component.editor_id(PRIMARY_SCOPE) != primary, "returning document revived retired editor identity")
    print("PASS draft text survives document switching; document editor lifetimes retire")
