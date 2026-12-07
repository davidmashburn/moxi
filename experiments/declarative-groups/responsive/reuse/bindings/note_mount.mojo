from moxi.authoring import UI
from keyed_scope import KeyedScope
from workspace import DraftKey
from review import ReviewQueue
from note_child import Note, caption, write_note


def mount_note(mut ui: UI[ReviewQueue], model: ReviewQueue, role: String, document: DraftKey):
    with KeyedScope(ui, role):
        ui.child(Note(model.note(document)), caption(role, document),
                 write_note, key=document.value)
