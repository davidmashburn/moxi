"""Incremental, page-clipped bounds of the current layer and visible artwork."""
from .studio import Studio
from .visibility import InkBounds, ink_vertex_bounds


def clipped(box: InkBounds, page: InkBounds) -> InkBounds:
    if not box.valid() or not box.overlaps(page):
        return InkBounds.empty()
    var result = InkBounds(max(page.x0,box.x0),max(page.y0,box.y0),
                           min(page.x1,box.x1),min(page.y1,box.y1))
    if result.x0 >= result.x1 or result.y0 >= result.y1:
        return InkBounds.empty()
    return result


struct DrawingExtent(ImplicitlyCopyable):
    """Visit the active layer first. Never expose partially measured bounds.

    The owner starts a new query when replacing the document. Revision and
    current layer changes within a document invalidate even completed results.
    """
    var layer: InkBounds
    var drawing: InkBounds
    var layer_ready: Bool
    var ready: Bool
    var _revision: UInt64
    var _active: Int
    var _page: InkBounds
    var _visited: Int
    var _position: Int
    var _vertex: Int
    var _partial: InkBounds
    var _total: InkBounds

    def __init__(out self):
        self.layer = InkBounds.empty()
        self.drawing = InkBounds.empty()
        self.layer_ready = False
        self.ready = False
        self._revision = 0
        self._active = -1
        self._page = InkBounds.empty()
        self._visited = 0
        self._position = 0
        self._vertex = 0
        self._partial = InkBounds.empty()
        self._total = InkBounds.empty()

    def matches(self, book: Studio, page: InkBounds) -> Bool:
        return (self._active == book.current_layer and self._revision == book.revision
                and self._page == page)

    def advance(mut self, book: Studio, page: InkBounds, budget: Int = 4096) -> Bool:
        if not self.matches(book,page):
            self = Self()
            self._revision = book.revision
            self._active = book.current_layer
            self._page = page
        var work = 0
        while not self.ready and work < budget:
            work += 1
            var i = (self._active+self._visited)%len(book.layers)
            ref row = book.layers[i]
            if row.style.visible:
                if row.plane >= 0:
                    # A placed bitmap has a frame, independent of transparent
                    # margins and masks. Ignore untouched, empty planes.
                    ref plane = book.planes[row.plane]
                    if plane.tile_count():
                        var box = InkBounds(Float64(row.origin.x),Float64(row.origin.y),
                                            Float64(row.origin.x+plane.width),Float64(row.origin.y+plane.height))
                        self._total = self._total.union(clipped(box,page))
                elif self._position < len(row.slots) and not self._total.contains(page):
                    var slot = row.slots[self._position]
                    ref mark = book.marks[slot]
                    if not mark.hidden and mark.layer == i:
                        var box = InkBounds.empty()
                        if self._position < row.visibility.count():
                            box = row.visibility.cached_bounds(self._position)
                        if not box.valid():
                            if mark.curve >= 0:
                                box = book.bounds(slot)
                            else:
                                # A single uncached freehand stroke can exceed
                                # the entire frame allowance. Resume mid-mark.
                                while self._vertex < len(mark.points) and work <= budget:
                                    var p = mark.points[self._vertex]
                                    self._partial = self._partial.union(
                                        InkBounds(p.x,p.y,p.x,p.y) if mark.filled else ink_vertex_bounds(p))
                                    self._vertex += 1
                                    work += 1
                                if self._vertex < len(mark.points):
                                    return False
                                var d = book.offset(slot)
                                var b = self._partial
                                box = InkBounds(b.x0+d.x,b.y0+d.y,b.x1+d.x,b.y1+d.y)
                        self._total = self._total.union(clipped(box,page))
                    self._partial = InkBounds.empty()
                    self._vertex = 0
                    self._position += 1
                    continue
            if not self._visited:
                self.layer = self._total
                self.layer_ready = True
            self._visited += 1
            self._position = 0
            if self._visited == len(book.layers) or self._total.contains(page):
                self.drawing = self._total
                self.ready = True
        return self.ready
