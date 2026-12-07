from moxi import ACTION_PRESS, ActionEvent, App, Event, Rect, TEXT_INPUT_VIEW_KIND, TextInputEvent
from moxi.authoring import HandlerHost
from library import Book, BookId, Bookmark, Catalog, Library
from reader import Reader
from workspace import DraftKey

comptime ReaderApp = App[HandlerHost[Reader]]
comptime FIELD = "book/41"
comptime SKETCH = "book/82"


def require(ok: Bool, why: String) raises:
    if not ok:
        raise Error(why)


def catalog(restored: Bool = False) -> Catalog:
    var lib = Library()
    if restored:
        lib.books.append(Book(SKETCH, "Field notes"))
        lib.books.append(Book(FIELD, "Travel notes"))
    else:
        lib.books.append(Book(FIELD, "Field notes"))
        lib.books.append(Book(SKETCH, "Sketchbook"))
    return Catalog(lib^)


def app_at(lib: Catalog, key: String) -> ReaderApp:
    return ReaderApp(HandlerHost(Reader(lib, Bookmark(BookId(key), DraftKey.BEACON))), Rect(0, 0, 412, 280))


def editor_id(app: ReaderApp, label: String) raises -> Int:
    for i in range(app.view.child_count()):
        var node = app.view.child(i)
        if node.kind == TEXT_INPUT_VIEW_KIND and node.semantics.label == label:
            return node.id
    raise Error("missing editor " + label)


def control(app: ReaderApp, label: String) raises -> Int:
    for i in range(app.view.child_count()):
        var node = app.view.child(i)
        if node.text == label:
            return node.id
    raise Error("missing control " + label)


def press(mut app: ReaderApp, label: String) raises:
    var event = Event(ActionEvent(ACTION_PRESS))
    event.set_target(control(app, label))
    require(app.dispatch(event), "press failed " + label)


def edit(id: Int) -> Event:
    var event = Event(TextInputEvent("!"))
    event.set_target(id)
    return event
