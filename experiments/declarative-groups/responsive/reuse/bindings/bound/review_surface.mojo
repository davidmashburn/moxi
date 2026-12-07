from moxi.authoring import UI
from review import ReviewQueue, ACTIVE, REFERENCE
from workspace import DraftKey
from note_child import destination
from note_mount import mount_note


@fieldwise_init
struct NoteBinding(ImplicitlyCopyable):
    var document: DraftKey

    def mount(self, mut ui: UI[ReviewQueue], model: ReviewQueue, role: String):
        mount_note(ui, model, role, self.document)


def declare_notes(mut ui: UI[ReviewQueue], model: ReviewQueue):
    NoteBinding(model.selected).mount(ui, model, ACTIVE)
    if model.pinned:
        NoteBinding(model.held).mount(ui, model, REFERENCE)
