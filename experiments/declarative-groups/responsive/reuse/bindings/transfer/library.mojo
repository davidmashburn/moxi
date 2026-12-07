from std.memory import ArcPointer
from workspace import DraftKey


@fieldwise_init
struct BookId(ImplicitlyCopyable):
    var value: String


@fieldwise_init
struct Bookmark(ImplicitlyCopyable):
    var book: BookId
    var page: DraftKey

    def encode(self) raises -> String:
        if not self.book.value:
            raise Error("bookmark needs a book ID")
        if self.page == DraftKey.ATLAS:
            return "atlas/" + self.book.value
        if self.page == DraftKey.BEACON:
            return "beacon/" + self.book.value
        raise Error("unknown bookmark page")

    @staticmethod
    def decode(wire: String) raises -> Self:
        var parts = wire.split("/", maxsplit=1)
        if len(parts) == 2 and parts[1]:
            var book = BookId(String(parts[1]))
            if parts[0] == "atlas":
                return Self(book, DraftKey.ATLAS)
            if parts[0] == "beacon":
                return Self(book, DraftKey.BEACON)
        raise Error("invalid bookmark")


struct Book(ImplicitlyCopyable):
    var id: BookId
    var title: String
    var atlas: String
    var beacon: String

    def __init__(out self, key: String, title: String):
        self.id = BookId(key)
        self.title = title
        self.atlas = title + " Atlas."
        self.beacon = title + " Beacon."

    def read(self, page: DraftKey) -> String:
        return self.atlas if page == DraftKey.ATLAS else self.beacon

    def write(mut self, page: DraftKey, text: String):
        if page == DraftKey.ATLAS:
            self.atlas = text
        elif page == DraftKey.BEACON:
            self.beacon = text


struct Library:
    var books: List[Book]
    var saved: Optional[Bookmark]

    def __init__(out self):
        self.books = []
        self.saved = None

    def find(self, target: Bookmark) -> Int:
        if target.page == DraftKey.ATLAS or target.page == DraftKey.BEACON:
            for i in range(len(self.books)):
                if self.books[i].id.value == target.book.value:
                    return i
        return -1


comptime Catalog = ArcPointer[Library]
