from moxi.authoring import UI
from keyed_scope import KeyedScope
from workspace import scope_path


@fieldwise_init
struct EditorSlot(ImplicitlyCopyable):
    var key: String
    var wide_parent: Int
    var narrow_parent: Int

    def mount[S: ImplicitlyCopyable](self, mut ui: UI[S], document: String, label: String, value: String, save: def(mut S, String) thin -> None):
        with KeyedScope(ui, self.key):
            with KeyedScope(ui, document):
                ui.text_input(label, value, save)

    def destination(self, path: String, wide: Bool) -> Int:
        if path.startswith(scope_path(self.key) + "/"):
            return self.wide_parent if wide else self.narrow_parent
        return -1


def destination_for(path: String, wide: Bool, first: EditorSlot, second: EditorSlot) -> Int:
    var parent = first.destination(path, wide)
    if parent >= 0:
        return parent
    return second.destination(path, wide)
