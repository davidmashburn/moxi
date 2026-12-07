from moxi.authoring import UI
from editor_placement import EditorSlot, destination_for
from review import ReviewQueue, ACTIVE, REFERENCE, DETAIL, DRAWER, CONTEXT, name


def active() -> EditorSlot:
    return EditorSlot(ACTIVE, DETAIL, DRAWER)


def reference() -> EditorSlot:
    return EditorSlot(REFERENCE, CONTEXT, CONTEXT)


def declare_notes(mut ui: UI[ReviewQueue], model: ReviewQueue):
    active().mount(ui, String(model.selected.value), name(model.selected) + " note", model.note(model.selected), ReviewQueue.edit_active)
    if model.pinned:
        reference().mount(ui, String(model.held.value), "Pinned " + name(model.held), model.note(model.held), ReviewQueue.edit_held)


def destination(path: String, wide: Bool) -> Int:
    return destination_for(path, wide, active(), reference())
