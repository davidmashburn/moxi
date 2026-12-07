from moxi.authoring import UI
from workspace import DraftKey
from review import ReviewQueue, ACTIVE, REFERENCE
from note_child import caption, destination
from notebook import Notebook, PAGE, page_caption
from shared_editor import Editor

comptime ReviewEditor = Editor[ReviewQueue, ReviewQueue.note, ReviewQueue.save, caption]
comptime PageEditor = Editor[Notebook, Notebook.note, Notebook.save, page_caption]


def pinned_document(model: ReviewQueue) -> DraftKey:
    return model.held


def opened_document(model: Notebook) -> DraftKey:
    return model.opened


def declare_notes(mut ui: UI[ReviewQueue], model: ReviewQueue):
    ReviewEditor.mount(ui, model, ACTIVE, model.selected)
    if model.pinned:
        ReviewEditor.mount(ui, model, REFERENCE, pinned_document(model))


def declare_notebook(mut ui: UI[Notebook], model: Notebook):
    PageEditor.mount(ui, model, PAGE, opened_document(model))
