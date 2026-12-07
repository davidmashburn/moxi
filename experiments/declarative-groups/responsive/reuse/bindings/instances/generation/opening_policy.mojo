from moxi.authoring import MountKey

comptime BookKey = MountKey


struct Openings(ImplicitlyCopyable):
    var epochs: List[Int]

    def __init__(out self):
        self.epochs = [0, 0]

    def __init__(out self, *, copy: Self):
        self.epochs = copy.epochs.copy()

    def open(mut self, slot: Int) -> BookKey:
        self.epochs[slot] += 1
        return MountKey(slot, self.epochs[slot])
