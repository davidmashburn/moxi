"""Retained runtime for the counter demo."""

from moxi.column_runtime import ColumnRuntime
from moxi.geometry import Point, Rect
from moxi.paint import PaintCommand, PaintCommands
from moxi.style import default_button_style
from moxi.view_node import BUTTON_KIND
from moxi.widget import Widget
from .counter_view import CounterView


struct CounterRuntime:
    """Retained state for the composed counter screen."""

    var column: ColumnRuntime
    var label: Widget
    var button: Widget

    def __init__(out self):
        self.column = ColumnRuntime()
        self.label = Widget(0, "", Rect(0.0, 0.0, 0.0, 0.0))
        self.button = Widget(0, "", Rect(0.0, 0.0, 0.0, 0.0))

    def reconcile(mut self, view: CounterView):
        """Reconcile the complete declarative column."""
        self.column.reconcile(view.column)
        self.label = Widget(
            view.label.id,
            view.label.text,
            view.label.bounds,
        )
        self.button = Widget(
            view.button.id,
            view.button.text,
            view.button.bounds,
        )
        self.button.kind = BUTTON_KIND
        self.button.style = default_button_style()

    def paint(mut self) -> PaintCommands:
        return self.column.paint()

    def hit_test(self, position: Point) -> Int:
        return self.column.hit_test(position)

    def paint_label(self) -> PaintCommand:
        return PaintCommand(self.label.text, self.label.bounds)

    def paint_button(self) -> PaintCommand:
        return PaintCommand(
            BUTTON_KIND,
            self.button.id,
            0,
            self.button.text,
            self.button.bounds,
            self.button.style,
        )
