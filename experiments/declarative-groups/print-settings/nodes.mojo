from moxi.authoring import Screen, UI


trait Item(ImplicitlyCopyable, Deinitable):
    comptime Owner: Screen
    def emit(self, mut ui: UI[Self.Owner]): ...


@fieldwise_init
struct Label[S: Screen](Item):
    comptime Owner = Self.S
    var text: String

    def emit(self, mut ui: UI[Self.S]):
        ui.label(self.text)


@fieldwise_init
struct Button[S: Screen](Item):
    comptime Owner = Self.S
    var text: String
    var press: def(mut Self.S) thin -> None

    def emit(self, mut ui: UI[Self.S]):
        ui.button(self.text, self.press)


@fieldwise_init
struct Checkbox[S: Screen](Item):
    comptime Owner = Self.S
    var text: String
    var checked: Bool
    var change: def(mut Self.S, Bool) thin -> None

    def emit(self, mut ui: UI[Self.S]):
        ui.checkbox(self.text, self.checked, self.change)


@fieldwise_init
struct When[T: Item](Item):
    comptime Owner = Self.T.Owner
    var key: String
    var visible: Bool
    var child: Self.T

    def emit(self, mut ui: UI[Self.Owner]):
        if self.visible:
            ui.begin_scope(self.key)
            self.child.emit(ui)
            ui.end_scope()


def column[S: Screen, *Items: Item](mut ui: UI[S], var *items: *Items):
    comptime for i in range(len(Items)):
        comptime assert Items[i].Owner == S, "node belongs to a different screen"
        items[i].emit(rebind[UI[Items[i].Owner]](ui))
