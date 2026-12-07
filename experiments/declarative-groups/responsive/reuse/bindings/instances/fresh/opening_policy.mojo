comptime BookKey = Int


struct Openings(ImplicitlyCopyable):
    var next: Int

    def __init__(out self):
        self.next = 0

    def open(mut self, slot: Int) -> BookKey:
        var key = self.next
        self.next += 1
        return key
