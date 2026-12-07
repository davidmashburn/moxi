from moxi.authoring import Action, Pane, Screen, UI
from workspace import DraftKey
from note_pane import Note
from opening_policy import BookKey, Openings

comptime WEST = 0
comptime EAST = 1
comptime SWITCH = "Switch notebook"
comptime CLOSE = "Close West"
comptime OPEN = "Reopen West"
comptime REPLACE = "Replace West"
comptime REMEMBER = "Remember West Beacon"
comptime MARK = "Mark remembered page"


@fieldwise_init
struct PageRef(ImplicitlyCopyable):
    var book: BookKey
    var page: DraftKey


struct Notebook(Pane):
    comptime Context = NoneType
    var key: BookKey
    var title: String
    var atlas: String
    var beacon: String

    def __init__(out self, key: BookKey, title: String):
        self.key = key
        self.title = title
        self.atlas = title + " Atlas."
        self.beacon = title + " Beacon."

    def page(self, key: DraftKey) -> PageRef:
        return PageRef(self.key, key)

    def note(self, page: DraftKey) -> String:
        return self.atlas if page == DraftKey.ATLAS else self.beacon

    def save(mut self, page: DraftKey, text: String):
        if page == DraftKey.ATLAS:
            self.atlas = text
        elif page == DraftKey.BEACON:
            self.beacon = text

    def route_page(mut self, page: Int, action: Action[Note, String]):
        if page != DraftKey.ATLAS.value and page != DraftKey.BEACON.value:
            return
        var document = DraftKey(page)
        var note = Note(self.note(document))
        var label = String()
        action(note, label)
        self.save(document, note.text)

    def mount_page(self, mut ui: UI[Self, NoneType], page: DraftKey):
        var caption = self.title + (" Atlas" if page == DraftKey.ATLAS else " Beacon")
        ui.child(Note(self.note(page)), caption, Self.route_page, key=page.value)

    def render(self, mut ui: UI[Self, NoneType], context: NoneType):
        self.mount_page(ui, DraftKey.ATLAS)
        self.mount_page(ui, DraftKey.BEACON)


struct Shelf(Screen):
    var openings: Openings
    var west: Notebook
    var east: Notebook
    var west_open: Bool
    var west_first: Bool
    var remembered: Optional[PageRef]
    var mark_applied: Bool

    def __init__(out self):
        self.openings = Openings()
        self.west = Notebook(self.openings.open(WEST), "West")
        self.east = Notebook(self.openings.open(EAST), "East")
        self.west_open = True
        self.west_first = True
        self.remembered = None
        self.mark_applied = False

    def switch_book(mut self):
        self.west_first = not self.west_first

    def reopen(mut self):
        self.west = Notebook(self.openings.open(WEST), "New West")
        self.west_open = True

    def toggle_west(mut self):
        if self.west_open:
            self.west_open = False
        else:
            self.reopen()

    def remember(mut self):
        self.remembered = self.west.page(DraftKey.BEACON)

    def resolve(self, key: BookKey) -> Int:
        if self.west_open and self.west.key == key:
            return WEST
        if self.east.key == key:
            return EAST
        return -1

    def mark(mut self):
        self.mark_applied = False
        if self.remembered:
            var target = self.remembered.value()
            var slot = self.resolve(target.book)
            if slot == WEST:
                self.west.save(target.page, "Marked.")
            elif slot == EAST:
                self.east.save(target.page, "Marked.")
            self.mark_applied = slot != -1

    def route_book(mut self, key: BookKey, action: Action[Notebook, NoneType]):
        var slot = self.resolve(key)
        var context: NoneType = None
        if slot == WEST:
            action(self.west, context)
        elif slot == EAST:
            action(self.east, context)

    def mount(self, mut ui: UI[Self], book: Notebook):
        ui.child(book, None, Self.route_book, key=book.key)

    def render(self, mut ui: UI[Self]):
        ui.button(SWITCH, Self.switch_book, enabled=self.west_open)
        ui.button(CLOSE if self.west_open else OPEN, Self.toggle_west)
        ui.button(REPLACE, Self.reopen, enabled=self.west_open)
        ui.button(REMEMBER, Self.remember, enabled=self.west_open)
        ui.button(MARK, Self.mark, enabled=Bool(self.remembered))
        if self.west_open and self.west_first:
            self.mount(ui, self.west)
        self.mount(ui, self.east)
        if self.west_open and not self.west_first:
            self.mount(ui, self.west)
