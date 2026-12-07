from moxi.authoring import UI
from workspace import PRIMARY_SCOPE, DUPLICATE_SCOPE, PRIMARY_LABEL, DUPLICATE_LABEL
from desk import Desk, DETAIL, DRAWER, PINNED
from editor_slot import EditorSlot


def primary() -> EditorSlot:
    return EditorSlot(PRIMARY_SCOPE, PRIMARY_LABEL, DETAIL, DRAWER)


def pinned() -> EditorSlot:
    return EditorSlot(DUPLICATE_SCOPE, DUPLICATE_LABEL, PINNED, PINNED)


def declare_editors(mut ui: UI[Desk], model: Desk):
    primary().mount(ui, model)
    if model.draft.duplicated:
        pinned().mount(ui, model)


def destination(path: String, wide: Bool) -> Int:
    var main = primary()
    if main.contains(path):
        return main.parent(wide)
    var copy = pinned()
    if copy.contains(path):
        return copy.parent(wide)
    return -1
