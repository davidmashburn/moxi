from card import Card
from moxi.authoring import UI
from moxi_demo.authoring_examples.shared import Document


def toolbar(mut ui: UI[Card, Document], card: Card, document: Document):
    ui.button("Save", Card.save, enabled=Bool(card.draft))


def detail(mut ui: UI[Card, Document], card: Card, document: Document):
    ui.text_input("Draft", card.draft.value().text, Card.edit)


def empty(mut ui: UI[Card, Document], card: Card, document: Document):
    ui.label("No draft")
