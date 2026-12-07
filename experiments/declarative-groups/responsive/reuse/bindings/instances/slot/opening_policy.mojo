comptime BookKey = Int


@fieldwise_init
struct Openings(ImplicitlyCopyable):
    def open(mut self, slot: Int) -> BookKey:
        return slot
