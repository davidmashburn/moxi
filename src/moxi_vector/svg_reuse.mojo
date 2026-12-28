"""Keep bounded source attributes for independent local SVG instances."""
from .svg_markup import Attributes


def _local(key: String) -> Bool:
    if not 1 <= key.byte_length() <= 128:
        return False
    for byte in key.as_bytes():
        var b = Int(byte)
        if not (48 <= b <= 57 or 65 <= b <= 90 or 97 <= b <= 122 or b == 45 or b == 46 or b == 95):
            return False
    return True


@fieldwise_init
struct Template(Movable):
    var name: String
    var a: Attributes
    var size: Int
    var depth: Int
    var end: Int
    var unchecked: Bool


@fieldwise_init
struct _Open(Movable):
    var key: String
    var first: Int
    var before: Int


struct Templates(Movable):
    # All targets share one preorder stream. A nested target costs just
    # an index in the table, never another copy of its descendants.
    var entries: List[Template]
    var ready: Dict[String,Int]
    var pending: List[_Open]
    var retained: Int
    var work: Int

    def __init__(out self):
        self.entries = List[Template]()
        self.ready = Dict[String,Int]()
        self.pending = List[_Open]()
        self.retained = 0
        self.work = 0

    def invalidate(mut self):
        # An unrecorded child makes every open ancestor ineligible for use.
        # Already completed siblings remain valid targets.
        self.pending.clear()

    def finish(mut self, depth: Int):
        if not len(self.pending):
            return
        if self.entries[self.pending[len(self.pending)-1].first].depth != depth:
            return
        var top = self.pending.pop()
        self.entries[top.first].end = len(self.entries)
        self.entries[top.first].size = self.retained-top.before
        if _local(top.key):
            self.ready[top.key] = top.first

    def remember(mut self, name: String, a: Attributes, depth: Int, definition: Bool):
        # A large drawing with many id attributes should still open. References
        # to an uncached element fail instead of discarding visible artwork.
        var key = a.get("id")
        if not _local(key) and not len(self.pending):
            return
        var size = 128+key.byte_length()
        for i in range(len(a.keys)):
            size += 64+a.keys[i].byte_length()+a.values[i].byte_length()
        if self.retained+size > 4*1024*1024 or len(self.entries) >= 8192:
            self.invalidate()
            return
        var index = len(self.entries)
        if name == "g":
            self.pending.append(_Open(key,index,self.retained))
        elif _local(key):
            self.ready[key] = index
        self.retained += size
        var stored = Attributes()
        for i in range(len(a.keys)):
            ref attr = a.keys[i]
            # Already checked in the original namespace scope. Editor labels,
            # namespace declarations and the id do not belong to a clone.
            if attr != "id" and attr != "xmlns" and ":" not in attr:
                stored.keys.append(attr)
                stored.values.append(a.values[i])
        self.entries.append(Template(name,stored^,size,depth,index+1,definition))

    def resolve(mut self, href: String) raises -> Int:
        if not href.startswith("#"):
            raise Error("Expected local SVG reference")
        var key = String(from_utf8=href.as_bytes()[1:])
        if not _local(key) or key not in self.ready:
            raise Error("Unknown or unsupported SVG reference")
        var first = self.ready[key]
        self.work += self.entries[first].size
        if self.work > 32*1024*1024:
            raise Error("SVG reference work limit")
        return first
