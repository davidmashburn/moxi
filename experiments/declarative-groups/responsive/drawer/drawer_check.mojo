from moxi import App, Rect, Event, ActionEvent, ACTION_PRESS, FocusEvent, TextInputEvent, KeyEvent, CompositionEvent, KEY_HOME, KEY_RIGHT, MOD_SHIFT, TEXT_INPUT_VIEW_KIND
from moxi.authoring import QueuedEvent
from workspace import ATLAS_LABEL, BEACON_LABEL
from desk import DrawerWorkspace, DETAIL, DRAWER, PINNED, CLOSE, OPEN, PIN, UNPIN

comptime Trial = App[DrawerWorkspace]


def require(ok: Bool, why: String) raises:
    if not ok:
        raise Error(why)


def find(app: Trial, text: String) raises -> Int:
    for i in range(app.view.child_count()):
        var node = app.view.child(i)
        if node.text == text:
            return node.id
    raise Error("missing " + text)


def editor_at(app: Trial, parent: Int) raises -> Int:
    for i in range(app.view.child_count()):
        var node = app.view.child(i)
        if node.kind == TEXT_INPUT_VIEW_KIND and node.parent_id == parent:
            return node.id
    raise Error("missing editor in panel")


def press(mut app: Trial, label: String) raises:
    var event = Event(ActionEvent(ACTION_PRESS))
    event.set_target(find(app, label))
    require(app.dispatch(event), "button press rejected")


def edit(target: Int, value: String) -> Event:
    var event = Event(TextInputEvent(value))
    event.set_target(target)
    return event


def deliver_visible(mut app: Trial, packet: QueuedEvent) -> Bool:
    if not app.component.host.accepts(packet):
        return False
    for i in range(app.view.child_count()):
        if app.view.child(i).id == packet.event.target:
            return app.update(packet.event)
    return False


def main() raises:
    var app = Trial(DrawerWorkspace(), Rect(0, 0, 1040, 610))
    var primary = editor_at(app, DETAIL)
    _ = app.dispatch(Event(FocusEvent(primary)))
    _ = app.dispatch(Event(KeyEvent(KEY_HOME)))
    _ = app.dispatch(Event(KeyEvent(KEY_RIGHT, MOD_SHIFT)))
    _ = app.dispatch(Event(CompositionEvent("かな", 0, 1)))
    var queued = app.component.host.queue(edit(primary, "Z"))
    _ = app.resize(Rect(0, 0, 480, 610))
    require(editor_at(app, DRAWER) == primary and app.focus_id() == primary, "drawer remounted or blurred primary")
    var state = app.component.host.ui.controls[app.component.host.ui.index(primary)].editor
    require(state.selected_text() == "A" and state.composition == "かな", "move lost selection or marked text")
    press(app, PIN)
    var copy = editor_at(app, PINNED)
    var second = app.component.host.ui.controls[app.component.host.ui.index(copy)].editor
    require(copy != primary and second.text == state.text and second.selected_text() == "" and second.composition == "", "pin inherited primary state")
    var a = app.view.bounds_for(primary)
    var b = app.view.bounds_for(copy)
    require(a.y == b.y and a.x + a.width <= b.x and b.width > 100 and a.y > 300, "editors are not adjacent in the bottom drawer")
    require(deliver_visible(app, queued), "delayed text missed moved primary")
    require(app.component.host.root.draft.atlas.startswith("Ztlas") and app.component.host.ui.controls[app.component.host.ui.index(copy)].editor.text == app.component.host.root.draft.atlas, "queued edit missed selection or failed to sync")
    var retired = app.component.host.queue(edit(copy, "stale"))
    press(app, UNPIN)
    press(app, PIN)
    require(editor_at(app, PINNED) != copy and not deliver_visible(app, retired), "repin revived stale input")
    var hidden = app.component.host.queue(edit(primary, "hidden"))
    press(app, CLOSE)
    require(not deliver_visible(app, hidden) and app.focus_id() != primary, "closed drawer accepted input or kept focus")
    press(app, OPEN)
    require(editor_at(app, DRAWER) == primary, "reopening remounted primary")
    _ = app.resize(Rect(0, 0, 1040, 610))
    require(editor_at(app, DETAIL) == primary, "return to wide layout remounted primary")
    var old_document = app.component.host.queue(edit(primary, "old document"))
    var atlas_text = app.component.host.root.draft.atlas
    press(app, BEACON_LABEL)
    require(editor_at(app, DETAIL) != primary and not deliver_visible(app, old_document), "document switch accepted stale input")
    press(app, ATLAS_LABEL)
    require(not deliver_visible(app, old_document) and app.component.host.root.draft.atlas == atlas_text, "return to Atlas revived stale input")
    print("PASS move, pin, delayed input, retirement, drawer close/reopen, wide return and document switch")
