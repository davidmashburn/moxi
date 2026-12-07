from moxi.authoring import Action, Pane, UI
from review import ReviewQueue, ACTIVE, REFERENCE, DETAIL, DRAWER, CONTEXT, name
from workspace import DraftKey, scope_path


@fieldwise_init
struct Note(Pane):
    comptime Context = String
    var text: String

    def replace(mut self, value: String):
        self.text = value

    def render(self, mut ui: UI[Self, String], label: String):
        ui.text_input(label, self.text, Self.replace)


def write_note(mut queue: ReviewQueue, key: Int, action: Action[Note, String]):
    if key != DraftKey.ATLAS.value and key != DraftKey.BEACON.value:
        return
    var document = DraftKey(key)
    var current = Note(queue.note(document))
    # The label is render-only. Note.replace receives the current note and new text.
    var label = String()
    action(current, label)
    queue.save(document, current.text)


def caption(role: String, document: DraftKey) -> String:
    return "Pinned " + name(document) if role == REFERENCE else name(document) + " note"


def destination(path: String, wide: Bool) -> Int:
    if path.startswith(scope_path(ACTIVE) + "/"):
        return DETAIL if wide else DRAWER
    if path.startswith(scope_path(REFERENCE) + "/"):
        return CONTEXT
    return -1
