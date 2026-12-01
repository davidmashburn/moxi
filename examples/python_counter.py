"""Run with the prebuilt moxi-python-component host."""
from moxi.component import ColumnView, Component, Node, NodeKind


class Counter(Component):
    def __init__(self):
        self.count = 0

    def build(self, bounds):
        view = ColumnView(bounds, padding=24)
        view.add(Node(1, NodeKind.LABEL, f"Count: {self.count}"))
        view.add(Node(2, NodeKind.BUTTON, "Increment"))
        return view

    def update(self, event, view):
        if event.is_activation and event.target == 2:
            self.count += 1
            return True
        return False


def create_component():
    return Counter()
