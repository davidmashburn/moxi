from moxi.authoring import Action, MountKey, Screen, UI
from library import Bookmark, Catalog
from note_pane import Note
from workspace import DraftKey

comptime REMEMBER = "Bookmark page"
comptime FOLLOW = "Open bookmark"
comptime CLOSE = "Close document"


struct Reader(Screen):
    var library: Catalog
    var current: Optional[Bookmark]
    var opening: Int
    var missing: Bool

    def __init__(out self, library: Catalog, start: Bookmark):
        self.library = library
        self.current = None
        self.opening = 0
        self.missing = False
        self.follow(start)

    def follow(mut self, target: Bookmark):
        self.missing = self.library[].find(target) < 0
        if self.missing:
            return
        if not self.current or self.current.value().book.value != target.book.value or self.current.value().page != target.page:
            self.opening += 1
        self.current = target

    def close(mut self):
        self.current = None
        self.missing = False

    def remember(mut self):
        self.library[].saved = self.current

    def open_saved(mut self):
        if self.library[].saved:
            var target = self.library[].saved.value()
            self.follow(target)

    def route(mut self, key: MountKey, action: Action[Note, String]):
        if not self.current:
            return
        var target = self.current.value()
        var index = self.library[].find(target)
        if index < 0 or key != MountKey(target.page.value, self.opening):
            return
        var note = Note(self.library[].books[index].read(target.page))
        var context = String()
        action(note, context)
        self.library[].books[index].write(target.page, note.text)

    def render(self, mut ui: UI[Self]):
        ui.button(REMEMBER, Self.remember, enabled=Bool(self.current))
        ui.button(FOLLOW, Self.open_saved)
        ui.button(CLOSE, Self.close, enabled=Bool(self.current))
        if self.missing:
            ui.label("Book unavailable")
        if self.current:
            var target = self.current.value()
            var i = self.library[].find(target)
            if i >= 0:
                var book = self.library[].books[i]
                var label = book.title + (" Atlas" if target.page == DraftKey.ATLAS else " Beacon")
                ui.child(Note(book.read(target.page)), label, Self.route, key=MountKey(target.page.value, self.opening))
