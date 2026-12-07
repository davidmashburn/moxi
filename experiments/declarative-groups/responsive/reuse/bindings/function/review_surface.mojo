from moxi.authoring import UI
from review import ReviewQueue, ACTIVE, REFERENCE
from note_child import destination
from note_mount import mount_note


def declare_notes(mut ui: UI[ReviewQueue], model: ReviewQueue):
    mount_note(ui, model, ACTIVE, model.selected)
    if model.pinned:
        mount_note(ui, model, REFERENCE, model.held)
