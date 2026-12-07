from moxi.authoring import Action, Screen, UI
from keyed_scope import KeyedScope
from note_pane import Note
from workspace import DraftKey


@fieldwise_init
struct DocumentRef[Owner: Screen](ImplicitlyCopyable):
    var document: DraftKey


struct Editor[
    Owner: Screen,
    read: def(Owner, DraftKey) thin -> String,
    save: def(mut Owner, var DraftKey, String) thin -> None,
    caption: def(String, DraftKey) thin -> String,
]:
    @staticmethod
    def route(mut owner: Self.Owner, key: Int, action: Action[Note, String]):
        if key != DraftKey.ATLAS.value and key != DraftKey.BEACON.value:
            return
        var document = DraftKey(key)
        var current = Note(Self.read(owner, document))
        var label = String()
        action(current, label)
        Self.save(owner, document, current.text)

    @staticmethod
    def mount(mut ui: UI[Self.Owner], owner: Self.Owner, role: String, document: DraftKey):
        with KeyedScope(ui, role):
            ui.child(Note(Self.read(owner, document)), Self.caption(role, document),
                     Self.route, key=document.value)

    @staticmethod
    def mount_ref(mut ui: UI[Self.Owner], owner: Self.Owner, role: String, reference: DocumentRef[Self.Owner]):
        Self.mount(ui, owner, role, reference.document)
