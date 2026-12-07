from moxi.authoring import UI
from editor_placement import EditorSlot, destination_for
from workspace import PRIMARY_SCOPE, DUPLICATE_SCOPE, PRIMARY_LABEL, DUPLICATE_LABEL
from desk import Desk, DETAIL, DRAWER, PINNED


def primary() -> EditorSlot:
    return EditorSlot(PRIMARY_SCOPE, DETAIL, DRAWER)


def pinned() -> EditorSlot:
    return EditorSlot(DUPLICATE_SCOPE, PINNED, PINNED)


def declare_editors(mut ui: UI[Desk], model: Desk):
    var document = String(model.draft.selected.value)
    primary().mount(ui, document, PRIMARY_LABEL, model.draft.text(), Desk.edit)
    if model.draft.duplicated:
        pinned().mount(ui, document, DUPLICATE_LABEL, model.draft.text(), Desk.edit)


def destination(path: String, wide: Bool) -> Int:
    return destination_for(path, wide, primary(), pinned())
