from moxi import ACTION_PRESS, ActionEvent, App, Event, FocusEvent, Rect, TEXT_INPUT_VIEW_KIND, TextInputEvent
from moxi.authoring import HandlerHost, deliver
from editors import Workspace

comptime Lesson = App[HandlerHost[Workspace]]


def require(ok: Bool, message: String) raises:
    if not ok:
        raise Error(message)


def editors(app: Lesson) -> List[Int]:
    var ids = List[Int]()
    for i in range(app.view.child_count()):
        var node = app.view.child(i)
        if node.kind == TEXT_INPUT_VIEW_KIND:
            ids.append(node.id)
    return ids^


def buttons(app: Lesson, label: String) -> List[Int]:
    var ids = List[Int]()
    for i in range(app.view.child_count()):
        var node = app.view.child(i)
        if node.text == label:
            ids.append(node.id)
    return ids^


def press(mut app: Lesson, label: String) raises:
    var ids = buttons(app, label)
    require(len(ids) > 0, "missing button " + label)
    var event = Event(ActionEvent(ACTION_PRESS))
    event.set_target(ids[0])
    require(app.dispatch(event), "press failed")


def replacement(id: Int, value: String) -> Event:
    var event = Event(TextInputEvent(value, 0, 1000000))
    event.set_target(id)
    return event


def shown(app: Lesson, id: Int) raises -> String:
    for i in range(app.view.child_count()):
        var node = app.view.child(i)
        if node.id == id:
            return node.text
    raise Error("missing editor")


def main() raises:
    var app = Lesson(HandlerHost(Workspace()), Rect(0, 0, 520, 740))
    var first = editors(app)[0]
    var prior_clear = app.component.capture(buttons(app, "Clear draft")[0])
    press(app, "Clear draft")
    require(len(buttons(app, "Clear draft")) == 1 and editors(app)[0] == first and shown(app, first) == "", "clear shifted editor")
    require(app.dispatch(replacement(first, "First")), "refill failed")
    require(len(buttons(app, "Clear draft")) == 2, "clear did not return")
    require(not deliver(app, prior_clear) and shown(app, first) == "First", "retired Clear erased the refilled draft")
    press(app, "Pin first draft")
    var pin = editors(app)[2]
    require(pin != first, "duplicate shares input ID")
    var queued = app.component.queue(replacement(pin, "Revised"))
    _ = app.dispatch(Event(FocusEvent(first)))
    var y = app.view.bounds_for(first).y
    press(app, "Reverse")
    require(editors(app)[1] == first and app.focus_id() == first and app.view.bounds_for(first).y > y, "move lost focused editor")
    require(deliver(app, queued), "pending pin edit rejected")
    ref entries = app.component.root.editors.entries
    require(entries[0].value.draft == "Second" and entries[1].value.draft == "Revised", "pin edited the wrong draft")
    require(shown(app, first) == "Revised" and shown(app, pin) == "Revised", "duplicate text diverged")
    _ = app.dispatch(Event(FocusEvent(pin)))
    press(app, "Move pin above")
    require(editors(app)[0] == pin and app.focus_id() == pin and deliver(app, queued), "moved pin lost focus or queued input")
    press(app, "Move pin below")
    require(editors(app)[2] == pin, "return moved pin to a new lifetime")
    press(app, "Pin first draft")
    require(not deliver(app, queued) and shown(app, editors(app)[2]) == "Second", "repin kept stale edit")
    var current = app.component.queue(replacement(editors(app)[2], "stale"))
    press(app, "New drafts")
    require(len(editors(app)) == 2 and not deliver(app, current) and shown(app, editors(app)[0]) == "New first", "reset retained pin")
    print("PASS conditional clear, focused move, delayed duplicate edit, repin and reset")
