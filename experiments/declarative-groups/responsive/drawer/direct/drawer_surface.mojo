from moxi.authoring import UI
from keyed_scope import KeyedScope
from workspace import PRIMARY_SCOPE, DUPLICATE_SCOPE, PRIMARY_LABEL, DUPLICATE_LABEL, scope_path
from desk import Desk, DETAIL, DRAWER, PINNED


def declare_editors(mut ui: UI[Desk], model: Desk):
    with KeyedScope(ui, PRIMARY_SCOPE):
        with KeyedScope(ui, String(model.draft.selected.value)):
            ui.text_input(PRIMARY_LABEL, model.draft.text(), Desk.edit)
    if model.draft.duplicated:
        with KeyedScope(ui, DUPLICATE_SCOPE):
            with KeyedScope(ui, String(model.draft.selected.value)):
                ui.text_input(DUPLICATE_LABEL, model.draft.text(), Desk.edit)


def destination(path: String, wide: Bool) -> Int:
    if path.startswith(scope_path(PRIMARY_SCOPE) + "/"):
        return DETAIL if wide else DRAWER
    if path.startswith(scope_path(DUPLICATE_SCOPE) + "/"):
        return PINNED
    return -1
