from moxi.authoring import UI
from keyed_scope import KeyedScope
from workspace import scope_path
from desk import Desk


@fieldwise_init
struct EditorSlot(ImplicitlyCopyable):
    var key: String
    var label: String
    var wide_parent: Int
    var narrow_parent: Int

    def mount(self, mut ui: UI[Desk], model: Desk):
        with KeyedScope(ui, self.key):
            with KeyedScope(ui, String(model.draft.selected.value)):
                ui.text_input(self.label, model.draft.text(), Desk.edit)

    def contains(self, path: String) -> Bool:
        return path.startswith(scope_path(self.key) + "/")

    def parent(self, wide: Bool) -> Int:
        return self.wide_parent if wide else self.narrow_parent
