from moxi.authoring import Screen, UI
from surface import render_settings


@fieldwise_init
struct PrintSettings(Screen):
    var duplex: Bool
    var copies: Int

    var short_edge: Bool

    def set_short_edge(mut self, value: Bool):
        self.short_edge = value

    def set_duplex(mut self, value: Bool):
        self.duplex = value

    def add_copy(mut self):
        self.copies += 1

    def render(self, mut ui: UI[Self]):
        render_settings(ui, self)
