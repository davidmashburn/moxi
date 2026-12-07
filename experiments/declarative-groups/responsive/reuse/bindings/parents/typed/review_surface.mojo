from moxi.authoring import UI
from review import ReviewQueue, ACTIVE, REFERENCE
from note_child import caption, destination
from notebook import Notebook, PAGE, page_caption
from shared_editor import DocumentRef, Editor

comptime ReviewEditor = Editor[ReviewQueue, ReviewQueue.note, ReviewQueue.save, caption]
comptime PageEditor = Editor[Notebook, Notebook.note, Notebook.save, page_caption]


def pinned_document(model: ReviewQueue) -> DocumentRef[ReviewQueue]:
    return DocumentRef[ReviewQueue](model.held)


def opened_document(model: Notebook) -> DocumentRef[Notebook]:
    return DocumentRef[Notebook](model.opened)


def declare_notes(mut ui: UI[ReviewQueue], model: ReviewQueue):
    ReviewEditor.mount_ref(ui, model, ACTIVE, DocumentRef[ReviewQueue](model.selected))
    if model.pinned:
        ReviewEditor.mount_ref(ui, model, REFERENCE, pinned_document(model))


def declare_notebook(mut ui: UI[Notebook], model: Notebook):
    PageEditor.mount_ref(ui, model, PAGE, opened_document(model))
