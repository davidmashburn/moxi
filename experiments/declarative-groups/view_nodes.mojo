from trial import Group
from moxi.authoring import UI
from moxi_demo.authoring_examples.shared import Document, Draft


trait Item(ImplicitlyCopyable, Deinitable):
    def emit(self, mut ui: UI[Group, Document], group: Group, document: Document): ...


@fieldwise_init
struct Label(Item):
    var text: String

    def emit(self, mut ui: UI[Group, Document], group: Group, document: Document):
        ui.label(self.text)


@fieldwise_init
struct Button(Item):
    var text: String
    var on_click: def(mut Group, mut Document) thin -> None

    def emit(self, mut ui: UI[Group, Document], group: Group, document: Document):
        ui.button(self.text, self.on_click)


@fieldwise_init
struct When[T: Item](Item):
    var visible: Bool
    var child: Self.T

    def emit(self, mut ui: UI[Group, Document], group: Group, document: Document):
        if self.visible:
            self.child.emit(ui, group, document)


@fieldwise_init
struct DraftRows(Item):
    var key: Int
    var include: def(Group, Int, Draft, Document) thin -> Bool

    def emit(self, mut ui: UI[Group, Document], group: Group, document: Document):
        ui.begin_scope(String(self.key))
        for entry in group.drafts.entries:
            if self.include(group, entry.key, entry.value, document):
                ui.child(entry.value, document, Group.route_draft, key=entry.key)
        ui.end_scope()


struct Section[*Items: Item](Item):
    var key: String
    var items: Tuple[*Self.Items]

    def __init__(out self, key: String, var *items: *Self.Items):
        self.key = key
        self.items = Tuple(*items^)

    def emit(self, mut ui: UI[Group, Document], group: Group, document: Document):
        ui.begin_scope(self.key)
        comptime for i in range(len(Self.Items)):
            self.items[i].emit(ui, group, document)
        ui.end_scope()
