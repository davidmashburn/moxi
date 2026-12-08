"""Collection keys belong to entries, so they travel with reordered drafts."""
from moxi.authoring import Action, Keyed, KeyedScope, Pane, Screen, UI, field

comptime EDITORS = 1


struct Editor(Pane):
    comptime Context = NoneType
    var draft: String

    def __init__(out self, draft: String):
        self.draft = draft

    def change(mut self, text: String):
        self.draft = text

    def clear(mut self):
        self.draft = ""

    def render(self, mut ui: UI[Self, NoneType], context: NoneType):
        if self.draft:
            with KeyedScope(ui, "clear"):
                ui.button("Clear draft", Self.clear)
        ui.text_input("Draft", self.draft, Self.change)


struct Workspace(Screen):
    var editors: Keyed[Editor]
    var pinned: Optional[Int]
    var pin_above: Bool

    def __init__(out self):
        self.pin_above = False
        self.editors = Keyed[Editor]()
        self.pinned = None
        _ = self.editors.append(Editor("First"))
        _ = self.editors.append(Editor("Second"))

    def reverse(mut self):
        var first = self.editors.entries[0]
        self.editors.entries[0] = self.editors.entries[1]
        self.editors.entries[1] = first

    def new_drafts(mut self):
        self.pinned = None
        self.editors.reset()
        _ = self.editors.append(Editor("New first"))
        _ = self.editors.append(Editor("New second"))

    def pin_first(mut self):
        if len(self.editors.entries):
            self.pinned = self.editors.entries[0].key

    def route_pin(mut self, key: Int, action: Action[Editor, NoneType]):
        var context: NoneType = None
        self.editors.route(context, key, action)

    def move_pin(mut self):
        self.pin_above = not self.pin_above

    def render_pin(self, mut ui: UI[Self]):
        if self.pinned:
            with KeyedScope(ui, "pin"):
                for entry in self.editors.entries:
                    if entry.key == self.pinned.value():
                        ui.label("Pinned draft")
                        ui.child(entry.value, None, Self.route_pin, key=entry.key)

    def render(self, mut ui: UI[Self]):
        ui.button("Reverse", Self.reverse)
        ui.button("New drafts", Self.new_drafts)
        ui.button("Pin first draft", Self.pin_first)
        ui.button("Move pin below" if self.pin_above else "Move pin above", Self.move_pin, enabled=Bool(self.pinned))
        if self.pin_above:
            self.render_pin(ui)
        field["editors"](ui, self, NoneType(), key=EDITORS)
        if not self.pin_above:
            self.render_pin(ui)
