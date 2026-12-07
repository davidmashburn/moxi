from moxi import App, ActionEvent, ACTION_PRESS, Event, FocusEvent, KeyEvent, KEY_HOME, KEY_RIGHT, MOD_SHIFT, Rect, TEXT_INPUT_VIEW_KIND
from workspace import scope_path
from drawer_check import main as check_desk, edit, require
from review import ReviewWorkspace, ACTIVE, REFERENCE, NEXT, PIN, UNPIN, DETAIL, CONTEXT, DRAWER

comptime QueueApp = App[ReviewWorkspace]


def button(app: QueueApp, label: String) raises -> Int:
    for i in range(app.view.child_count()):
        var node = app.view.child(i)
        if node.text == label:
            return node.id
    raise Error("missing button " + label)


def press(mut app: QueueApp, label: String) raises:
    var event = Event(ActionEvent(ACTION_PRESS))
    event.set_target(button(app, label))
    require(app.dispatch(event), "press failed")


def editor(app: QueueApp, role: String, parent: Int) raises -> Int:
    for i in range(app.view.child_count()):
        var node = app.view.child(i)
        if node.kind == TEXT_INPUT_VIEW_KIND and node.parent_id == parent:
            var index = app.component.host.ui.index(node.id)
            if app.component.host.ui.controls[index].path.startswith(scope_path(role) + "/"):
                return node.id
    raise Error("missing " + role + " in expected panel")


def main() raises:
    check_desk()
    var app = QueueApp(ReviewWorkspace(), Rect(0, 0, 1040, 610))
    var old_active = editor(app, ACTIVE, DETAIL)
    var stale = app.component.host.queue(edit(old_active, "old"))
    press(app, PIN)
    var held = editor(app, REFERENCE, CONTEXT)
    require(old_active != held, "pin reused active editor")
    _ = app.dispatch(Event(FocusEvent(held)))
    _ = app.dispatch(Event(KeyEvent(KEY_HOME)))
    _ = app.dispatch(Event(KeyEvent(KEY_RIGHT, MOD_SHIFT)))
    var saved = app.component.host.queue(edit(held, "P"))
    press(app, NEXT)
    require(not app.component.host.accepts(stale) and editor(app, ACTIVE, DETAIL) != old_active, "active review did not retire")
    _ = app.resize(Rect(0, 0, 480, 610))
    var active = editor(app, ACTIVE, DRAWER)
    require(editor(app, REFERENCE, CONTEXT) == held and app.focus_id() == held, "pin moved to wrong panel or lost focus")
    require(app.component.host.accepts(saved) and app.update(saved.event), "pin lost its pending edit")
    require(app.component.host.root.atlas == "Pdd an example." and app.component.host.root.beacon == "Confirm the figures.", "pin edit missed its selection or changed the active review")
    require(app.dispatch(edit(active, "!")), "active edit rejected")
    require(app.component.host.root.beacon != "Confirm the figures." and app.component.host.root.atlas == "Pdd an example.", "active handler changed the pinned review")
    _ = app.resize(Rect(0, 0, 1040, 610))
    require(editor(app, REFERENCE, CONTEXT) == held and editor(app, ACTIVE, DETAIL) == active, "wide return changed identity")
    press(app, UNPIN)
    press(app, PIN)
    require(not app.component.host.accepts(saved) and editor(app, REFERENCE, CONTEXT) != held, "repin revived stale input")
    print("PASS queue pin lifetime, separate writes, compact placement and wide return")
