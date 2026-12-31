"""Component lifecycle and trait-conformance contract test."""

from moxi import test_check
from moxi import ComponentSlot
from moxi import App, ClickEvent, ColumnView, Component, Point, Rect
from moxi_demo import CounterState
from moxi import ActionEvent, Event, History, SessionState, session_decode, session_encode


struct SavedCounter(SessionState, Equatable, ImplicitlyCopyable):
    var count: Int

    def __init__(out self):
        self.count = 0


def increment(mut model: SavedCounter) raises:
    model.count += 1


struct UndoableCounter(Component):
    var model: SavedCounter
    var history: History[SavedCounter]
    var activations: Int

    comptime INCREMENT = 10
    comptime UNDO = 11

    def __init__(out self, model: SavedCounter) raises:
        self.model = model
        self.history = History[SavedCounter]()
        self.activations = 0

    def build(self, bounds: Rect) -> ColumnView:
        var view = ColumnView(bounds, 10, 4)
        view.add_label(1, String(self.model.count), 24)
        view.layout()
        return view^

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        if event.action_id == Self.UNDO:
            return self.history.undo(self.model)
        if event.action_id == Self.INCREMENT:
            self.activations += 1
            try:
                return self.history.edit(self.model, "Increment", increment)
            except:
                return False
        return False


def component_model_boundaries() raises:
    var bounds = Rect(0, 0, 200, 80)
    var initial = session_decode[SavedCounter]('{"count":4}')
    var app = App[UndoableCounter](UndoableCounter(initial), bounds)
    test_check(app.view.child(0).text == "4")
    test_check(app.dispatch(Event(ActionEvent(UndoableCounter.INCREMENT))))
    test_check(app.view.child(0).text == "5")
    var snapshot = session_encode(app.component.model)
    test_check(app.dispatch(Event(ActionEvent(UndoableCounter.UNDO))))
    test_check(app.view.child(0).text == "4" and app.component.activations == 1)
    var reopened = App[UndoableCounter](
        UndoableCounter(session_decode[SavedCounter](snapshot)), bounds,
    )
    test_check(reopened.view.child(0).text == "5" and reopened.component.activations == 0)
    test_check(not reopened.dispatch(Event(ActionEvent(UndoableCounter.UNDO))))


struct GreetingComponent(Component):
    def __init__(out self):
        pass

    def build(self, bounds: Rect) -> ColumnView:
        var view = ColumnView(bounds, 10.0, 4.0)
        view.add_label(7, "Hello from a component", 24.0)
        view.layout()
        return view^


def built_child_count[ComponentType: Component](component: ComponentType) -> Int:
    var view = component.build(Rect(0.0, 0.0, 200.0, 80.0))
    return view.child_count()


def main() raises:
    component_model_boundaries()
    var greeting = GreetingComponent()
    test_check(built_child_count(greeting) == 1)

    # Two instances of the same child mount under a nested parent without
    # sharing identity. Default height must retain intrinsic measurement.
    var parent = ColumnView(Rect(0.0, 0.0, 400.0, 240.0), 0.0, 0.0)
    var container = parent.add_column_to(-1, 90, 200.0, 0.0, 0.0)
    var first = ComponentSlot(GreetingComponent(), 91, 100)
    var second = ComponentSlot(GreetingComponent(), 92, 200)
    first.mount(parent, container, Rect(0.0, 0.0, 400.0, 60.0))
    second.mount(parent, container, Rect(0.0, 0.0, 400.0, 60.0), 60.0)
    parent.layout()
    test_check(first.contains(107, parent))
    test_check(not first.contains(207, parent))
    test_check(second.contains(207, parent))
    test_check(parent.bounds_for(91).height > 24.0)
    test_check(parent.bounds_for(91).height < 60.0)
    test_check(parent.bounds_for(92).height == 60.0)
    var projected = first.project_view(parent)
    test_check(projected.child(0).id == 7)
    test_check(projected.child(0).text == "Hello from a component")

    var component = CounterState()
    test_check(built_child_count(component) == 3)

    var app = App[CounterState](component, Rect(0.0, 0.0, 384.0, 184.0))
    test_check(app.view.child_count() == 3)
    test_check(app.execution_build_count(0) == 1)
    test_check(app.paint().count() == 5)
    test_check(not app.update(ClickEvent(Point(12.0, 12.0))))
    test_check(app.component.count == 0)
    test_check(app.update(ClickEvent(Point(72.0, 130.0))))
    test_check(app.component.count == 1)
    test_check(app.execution_build_count(0) == 2)
    test_check(app.execution_work_counters().root_fallbacks == 1)
    test_check(app.view.child(1).text == "Count: 1")
    test_check(app.resize(Rect(0.0, 0.0, 480.0, 240.0)))
    test_check(app.execution_build_count(0) == 3)
    test_check(app.view.child(0).bounds.width == 416.0)

    print("Moxi component test passed")
