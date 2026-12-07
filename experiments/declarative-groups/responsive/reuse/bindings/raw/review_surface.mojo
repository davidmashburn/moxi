from moxi.authoring import UI
from keyed_scope import KeyedScope
from review import ReviewQueue, ACTIVE, REFERENCE
from note_child import Note, caption, destination, write_note


def declare_notes(mut ui: UI[ReviewQueue], model: ReviewQueue):
    with KeyedScope(ui, ACTIVE):
        ui.child(Note(model.note(model.selected)), caption(ACTIVE, model.selected),
                 write_note, key=model.selected.value)
    if model.pinned:
        with KeyedScope(ui, REFERENCE):
            ui.child(Note(model.note(model.held)), caption(REFERENCE, model.held),
                     write_note, key=model.held.value)
