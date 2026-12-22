"""A component owns slot layout, draft state, scopes, and action routes."""
from moxi.authoring import Action, Keyed, Pane, Screen, UI
from moxi_demo.authoring_examples.shared import Document, Draft
from surface import toolbar, detail, empty


struct Card(Pane):
    comptime Context = Document
    var draft: Optional[Draft]
    var draft_generation: Int

    def __init__(out self, draft: Optional[Draft]):
        self.draft = draft
        self.draft_generation = 0

    def dirty(self, document: Document) -> Bool:
        return self.draft and self.draft.value().is_dirty(document)

    def edit(mut self, value: String):
        if self.draft:
            self.draft.value().change(value)

    def save(mut self, mut document: Document):
        if self.draft:
            self.draft.value().apply(document)

    def revert(mut self, mut document: Document):
        if self.draft:
            self.draft.value().revert(document)

    def close(mut self, mut document: Document):
        self.draft = None

    def open_draft(mut self, mut document: Document):
        if not self.draft:
            self.draft_generation += 1
            self.draft = Draft(document.title)

    def render(self, mut ui: UI[Self, Document], document: Document):
        # Close and reopen can share one render. Retire both commands and input.
        ui.begin_scope(String("toolbar:", self.draft_generation) if self.draft else "empty_toolbar")
        toolbar(ui, self, document)
        ui.end_scope()
        if self.draft:
            ui.begin_scope(String("detail:", self.draft_generation))
            detail(ui, self, document)
        else:
            ui.begin_scope("empty")
            empty(ui, self, document)
        ui.end_scope()


struct Desk(Screen):
    var cards: Keyed[Card]
    var document: Document

    def __init__(out self):
        self.document = Document()
        self.cards = Keyed[Card]()
        _ = self.cards.append(Card(Draft(self.document.title)))
        _ = self.cards.append(Card(Draft("Second draft")))
        _ = self.cards.append(Card(None))

    def route_cards(mut self, key: Int, action: Action[Keyed[Card], Document]):
        action(self.cards, self.document)

    def render(self, mut ui: UI[Self]):
        ui.child(self.cards, self.document, Self.route_cards, key=1)
