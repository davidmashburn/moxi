"""Single-label reconciliation runtime."""

from .geometry import Rect
from .paint import PaintCommand
from .view_leaf import Label
from .widget import Widget


struct Runtime:
    """Reconciles one declarative Label into one retained Widget."""

    var widget: Widget

    def __init__(out self):
        self.widget = Widget(0, "", Rect(0.0, 0.0, 0.0, 0.0))

    def reconcile(mut self, view: Label):
        self.widget.id = view.id
        self.widget.text = view.text
        self.widget.bounds = view.bounds
        self.widget.semantics.label = view.text
        self.widget.semantics.bounds = view.bounds

    def paint(self) -> PaintCommand:
        return PaintCommand(self.widget.text, self.widget.bounds)
