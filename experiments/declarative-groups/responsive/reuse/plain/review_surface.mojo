from moxi.authoring import UI
from keyed_scope import KeyedScope
from workspace import DraftKey, scope_path
from review import ReviewQueue, ACTIVE, REFERENCE, DETAIL, DRAWER, CONTEXT, name


def note(mut ui: UI[ReviewQueue], role: String, document: DraftKey, label: String,
         value: String, save: def(mut ReviewQueue, String) thin -> None):
    with KeyedScope(ui, role):
        with KeyedScope(ui, String(document.value)):
            ui.text_input(label, value, save)


def declare_notes(mut ui: UI[ReviewQueue], model: ReviewQueue):
    note(ui, ACTIVE, model.selected, name(model.selected) + " note", model.note(model.selected), ReviewQueue.edit_active)
    if model.pinned:
        note(ui, REFERENCE, model.held, "Pinned " + name(model.held), model.note(model.held), ReviewQueue.edit_held)


def destination(path: String, wide: Bool) -> Int:
    if path.startswith(scope_path(ACTIVE) + "/"):
        return DETAIL if wide else DRAWER
    if path.startswith(scope_path(REFERENCE) + "/"):
        return CONTEXT if wide else DRAWER
    return -1
