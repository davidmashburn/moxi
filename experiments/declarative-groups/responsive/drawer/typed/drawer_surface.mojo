from moxi.authoring import UI
from keyed_scope import KeyedScope
from workspace import PRIMARY_SCOPE, DUPLICATE_SCOPE, PRIMARY_LABEL, DUPLICATE_LABEL, scope_path
from desk import Desk, DETAIL, DRAWER, PINNED


@fieldwise_init
struct DraftEditor(ImplicitlyCopyable):
    var document_key: String
    var text: String

    def emit(self, mut ui: UI[Desk], presentation: String, label: String):
        with KeyedScope(ui, presentation):
            with KeyedScope(ui, self.document_key):
                ui.text_input(label, self.text, Desk.edit)


def declare_editors(mut ui: UI[Desk], model: Desk):
    var editor = DraftEditor(String(model.draft.selected.value), model.draft.text())
    editor.emit(ui, PRIMARY_SCOPE, PRIMARY_LABEL)
    if model.draft.duplicated:
        editor.emit(ui, DUPLICATE_SCOPE, DUPLICATE_LABEL)


def destination(path: String, wide: Bool) -> Int:
    if path.startswith(scope_path(PRIMARY_SCOPE) + "/"):
        return DETAIL if wide else DRAWER
    if path.startswith(scope_path(DUPLICATE_SCOPE) + "/"):
        return PINNED
    return -1
