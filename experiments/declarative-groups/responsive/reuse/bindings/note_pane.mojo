from moxi.authoring import Pane, UI


@fieldwise_init
struct Note(Pane):
    comptime Context = String
    var text: String

    def replace(mut self, value: String):
        self.text = value

    def render(self, mut ui: UI[Self, String], label: String):
        ui.text_input(label, self.text, Self.replace)
