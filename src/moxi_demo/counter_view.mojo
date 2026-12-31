"""`CounterView`: the counter screen expressed as a small composed view tree."""


from moxi.column_view import ColumnView
from moxi.geometry import Point, Rect
from moxi.view_leaf import Button, Label


def make_counter_column(count: Int, bounds: Rect) -> ColumnView:
    """Build the counter's composed view tree from its current state."""
    var count_text = String("Count: ", count)
    var column = ColumnView(
        bounds,
        32.0,
        8.0,
    )
    var panel_width = bounds.width - 40.0
    var panel_height = bounds.height - 40.0
    if panel_width < 0.0:
        panel_width = 0.0
    if panel_height < 0.0:
        panel_height = 0.0
    column.set_panel(
        0,
        Rect(bounds.x + 20.0, bounds.y + 20.0, panel_width, panel_height),
    )
    column.add_label(1, "Moxi Counter", 28.0)
    column.add_label(2, count_text, 40.0)
    column.add_button(3, "Increment", 36.0)
    column.layout()
    return column^


struct CounterView:
    """The counter screen expressed as a small composed view tree."""

    var column: ColumnView
    var label: Label
    var button: Button

    def __init__(out self, count: Int):
        var count_text = String("Count: ", count)
        self.column = make_counter_column(
            count,
            Rect(0.0, 0.0, 384.0, 184.0),
        )

        self.label = Label(2, count_text, self.column.bounds_for(2))
        self.button = Button(
            3,
            "Increment",
            self.column.bounds_for(3),
        )

    def hit_test(self, position: Point) -> Int:
        """Route a point through the laid-out composed view tree."""
        return self.column.hit_test(position)
