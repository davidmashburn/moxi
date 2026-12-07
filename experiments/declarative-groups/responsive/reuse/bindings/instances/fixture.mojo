from moxi import ACTION_PRESS, ActionEvent, App, Event, Rect, TEXT_INPUT_VIEW_KIND
from moxi.authoring import HandlerHost
from shelf import Shelf

comptime ShelfApp = App[HandlerHost[Shelf]]


def require(ok: Bool, why: String) raises:
    if not ok:
        raise Error(why)


def app_at(bounds: Rect) -> ShelfApp:
    return ShelfApp(HandlerHost(Shelf()), bounds)


def editor(app: ShelfApp, name: String) raises -> Int:
    for i in range(app.view.child_count()):
        var node = app.view.child(i)
        if node.kind == TEXT_INPUT_VIEW_KIND and node.semantics.label == name:
            return node.id
    raise Error("missing editor " + name)


def button(app: ShelfApp, name: String) raises -> Int:
    for i in range(app.view.child_count()):
        var node = app.view.child(i)
        if node.text == name:
            return node.id
    raise Error("missing button " + name)


def press(mut app: ShelfApp, name: String) raises:
    var event = Event(ActionEvent(ACTION_PRESS))
    event.set_target(button(app, name))
    require(app.dispatch(event), "button failed: " + name)
