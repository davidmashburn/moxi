"""Native oracle using the same Screen and normal Moxi dispatch."""
from moxi import App, Rect, Point, Event, PointerEvent, POINTER_DOWN_KIND, POINTER_UP_KIND
from moxi.authoring import HandlerHost
from moxi.event import KEY_DOWN_KIND, KEY_ENTER, KEY_SPACE
from moxi_demo.authoring_examples.counter import Counter

def main():
    var app = App(HandlerHost(Counter()), Rect(0, 0, 320, 320))
    print(app.component.root.count)
    var bounds = app.view.bounds_for(app.focus_id())
    var point = Point(bounds.x + 5, bounds.y + 5)
    _ = app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, point)))
    _ = app.dispatch(Event(PointerEvent(POINTER_UP_KIND, point)))
    print(app.component.root.count)
    for key in [KEY_ENTER, KEY_SPACE]:
        var event = Event()
        event.kind = KEY_DOWN_KIND
        event.key = key
        _ = app.dispatch(event)
        print(app.component.root.count)
