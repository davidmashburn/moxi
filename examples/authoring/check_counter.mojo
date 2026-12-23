"""Check the counter through its button without opening a window."""
from counter import Counter
from moxi import App, Rect, BUTTON_KIND, test_check
from moxi.authoring import CapturedAction, HandlerHost, Screen, deliver


def require(condition: Bool, message: String):
    if not condition:
        print("FAIL:", message)
    test_check(condition)


def control[R: Screen & Deinitable](app: App[HandlerHost[R]], kind: Int, ordinal: Int) -> Int:
    var seen = 0
    for item in app.component.ui.controls:
        if item.active and item.kind == kind:
            if seen == ordinal:
                return item.id
            seen += 1
    require(False, "expected control exists")
    return -1


def check_increment(mut counter: App[HandlerHost[Counter]]) -> CapturedAction[Counter]:
    var increment = counter.component.capture(control(counter, BUTTON_KIND, 0))
    require(deliver(counter, increment), "button invokes model method")
    require(counter.component.root.count == 1, "increment is visible")
    return increment


def main():
    var counter = App(HandlerHost(Counter()), Rect(0, 0, 320, 200))
    _ = check_increment(counter)
    print("PASS: Count:", counter.component.root.count)
