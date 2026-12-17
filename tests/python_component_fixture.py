"""Exercise optional Python hooks through the compiled Mojo adapter."""
from dataclasses import dataclass

from moxi import RedoButton, Undo, UndoButton
from moxi.component import ColumnView, Component, EventKind, LocalDispatch, Node, NodeKind


@dataclass
class Count:
    count: int = 0


class HistoryCounter(Count, Component):
    history = Undo(Count)

    def build(self, bounds):
        view = ColumnView(bounds)
        view.add(Node(1, NodeKind.BUTTON, f"Count: {self.count}"))
        view.add(UndoButton(2, self.history))
        view.add(RedoButton(3, self.history))
        return view

    def update(self, event, view):
        if event.target == 1 and event.is_activation:
            self.count += 1
            return True
        return False


class Hooks(Component):
    def __init__(self):
        self.clipboard = ""
        self.cancel = False

    def build(self, bounds):
        view = ColumnView(bounds)
        view.add(Node(1, NodeKind.COLUMN, height=110))
        view.add(Node(2, NodeKind.TEXT_INPUT, self.clipboard, parent=1))
        return view

    def supports_localized_execution(self):
        return True

    def localized_view(self, bounds):
        view = self.build(bounds)
        view.add(Node(3, NodeKind.CHECKBOX, "Local", value=True))
        return view

    def localized_dispatch(self, event, view):
        assert event.kind is EventKind.CLICK and event.position.x == 10
        assert view.bounds_for(event.target).width > 0
        return LocalDispatch.RECOMPOSE

    def localized_last_child_nodes(self):
        return 3

    def localized_last_child_commands(self):
        return 5

    def update_retained(self, event, view):
        return event.is_activation and event.target == 2

    def clipboard_paste(self, target, text, view):
        self.clipboard = text
        return target == 2

    def clipboard_copy(self, target, view):
        return self.clipboard

    def clipboard_cut(self, target, view):
        text, self.clipboard = self.clipboard, ""
        return text

    def scroll_reset_target(self, event):
        return event.target

    def intercepts_pointer(self, event):
        return event.position.x == 10

    def reconcile_requests(self, requests):
        if self.cancel:
            requests.cancel(12)
        else:
            requests.request(12, "refresh", 3.0, "ready")
        self.cancel = True
