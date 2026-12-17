"""Exercise a Python-authored component through the ordinary native App."""
from std.python import Python
from moxi import App, ClickEvent, Event, Point, Rect, test_check
from moxi.event import (
    KEY_Z, MOD_COMMAND, MOD_SHIFT, POINTER_DOWN_KIND, POINTER_UP_KIND,
    KeyEvent, PointerEvent,
)
from moxi.tasks import RequestScheduler
from moxi.python_component import PythonComponent


def click_button(mut app: App[PythonComponent], id: Int):
    var bounds = app.view.bounds_for(id)
    var point = Point(bounds.x + 4, bounds.y + 4)
    _ = app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, point)))
    _ = app.dispatch(Event(PointerEvent(POINTER_UP_KIND, point)))


def main() raises:
    var module = Python.import_module("runpy").run_path("examples/python_counter.py")
    var counter = PythonComponent(module["create_component"]())
    var app = App[PythonComponent](counter, Rect(0, 0, 320, 200))
    test_check(app.view.child_count() == 2)
    test_check(app.view.child(0).text == "Count: 0")
    var button = app.view.bounds_for(2)
    test_check(app.update(ClickEvent(Point(button.x + 4, button.y + 4))))
    test_check(app.view.child(0).text == "Count: 1")
    test_check(app.resize(Rect(0, 0, 640, 320)))
    test_check(app.view.bounds_for(2).width > button.width)
    test_check(app.view.child(0).text == "Count: 1")
    test_check(app.paint().count() > 0)
    var fixture = Python.import_module("runpy").run_path("tests/python_component_fixture.py")
    test_check(counter.history_state() == -1)
    var tracked = App[PythonComponent](
        PythonComponent(fixture["HistoryCounter"]()), Rect(0, 0, 320, 200)
    )
    test_check(tracked.component.history_state() == 0)
    test_check(not tracked.view.child(1).enabled and not tracked.view.child(2).enabled)
    click_button(tracked, 1)
    test_check(tracked.view.child(0).text == "Count: 1")
    test_check(tracked.component.history_state() == 1)
    test_check(tracked.view.child(1).enabled and not tracked.view.child(2).enabled)
    click_button(tracked, 2)
    test_check(tracked.view.child(0).text == "Count: 0")
    test_check(tracked.component.history_state() == 2)
    test_check(not tracked.view.child(1).enabled and tracked.view.child(2).enabled)
    test_check(tracked.dispatch(Event(KeyEvent(KEY_Z, MOD_COMMAND | MOD_SHIFT))))
    test_check(tracked.view.child(0).text == "Count: 1")
    test_check(tracked.dispatch(Event(KeyEvent(KEY_Z, MOD_COMMAND))))
    test_check(tracked.view.child(0).text == "Count: 0")
    click_button(tracked, 3)
    test_check(tracked.view.child(0).text == "Count: 1")
    var hooks = PythonComponent(fixture["Hooks"]())
    test_check(hooks.supports_localized_execution())
    var local = hooks.localized_view(Rect(0, 0, 320, 200))
    test_check(local.child_count() == 3)
    var event = Event(ClickEvent(Point(10, 10)))
    event.set_target(2)
    test_check(hooks.localized_dispatch(event, local) == 2)
    test_check(hooks.localized_last_child_nodes() == 3)
    test_check(hooks.localized_last_child_commands() == 5)
    test_check(hooks.update_retained(event, local))
    # Instances can replace an inherited no-op hook while the host is live.
    var plain = PythonComponent(counter.api.Component())
    test_check(not plain.update_retained(event, local))
    _ = plain.builtins.setattr(plain.component, "update_retained", hooks.component.update_retained)
    test_check(plain.update_retained(event, local))
    test_check(hooks.intercepts_pointer(event))
    test_check(hooks.scroll_reset_target(event) == 2)
    test_check(hooks.clipboard_paste(2, "λ", local))
    test_check(hooks.clipboard_copy(2, local) == "λ")
    test_check(hooks.clipboard_cut(2, local) == "λ")
    test_check(hooks.clipboard_copy(2, local) == "")
    var requests = RequestScheduler()
    hooks.reconcile_requests(requests)
    test_check(requests.current(12).is_valid())
    hooks.reconcile_requests(requests)
    test_check(not requests.current(12).is_valid())
    print("Python component routed click, resize, and paint passed")
