from moxi import ColumnView, Component, Event, Rect
from moxi.web_reload import WebReloadState

comptime COUNT_BUTTON = 1
comptime CONTROLS = 10


struct Page(Component, WebReloadState):
    var count: Int

    def __init__(out self):
        self.count = 0

    def save_reload_state(self) -> String:
        return String(self.count)

    def restore_reload_state(mut self, state: String) -> Bool:
        try:
            self.count = Int(state)
            return True
        except:
            return False

    def build(self, bounds: Rect) -> ColumnView:
        var view = ColumnView(bounds, 0, 0)
        var column = view.add_column(CONTROLS, bounds.height, 12, 8)
        view.add_button_to(column, COUNT_BUTTON, String("Count: ", self.count), 36)
        view.layout()
        return view^

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        if not event.is_activation():
            return False
        if event.target == COUNT_BUTTON:
            self.count += 1
            return True
        return False
