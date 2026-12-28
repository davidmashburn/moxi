"""Color selected line art without modifying the strokes that define it."""
from moxi_vector.cells import Boundaries, Cells
from moxi_vector.studio import Studio, BEHIND_IMAGES
from moxi_vector.visibility import paint_position
from moxi_vector.stacking import STACK_LIMIT
from moxi_vector.cell_fit import BoundaryFit

comptime SOURCES = 64


def boundaries(book: Studio, slots: List[Int], scale: Float64) raises -> BoundaryFit:
    if not 0 < len(slots) <= SOURCES or not scale > 0:
        raise Error("Select 1–64 strokes")
    var graph = BoundaryFit(scale)
    var previous = -1
    for slot in slots:
        if slot <= previous or not book.can_touch(slot) or book.marks[slot].filled:
            raise Error("Select strokes without fills")
        previous = slot
        var d = book.offset(slot)
        ref mark = book.marks[slot]
        if mark.curve >= 0:
            graph.path(book.curves[Int(mark.curve)],d.x,d.y)
        else:
            graph.ink(mark.points,d.x,d.y)
    return graph^


struct Bucket(Movable):
    var first: Int
    var positions: List[Int]
    var fit: BoundaryFit
    var source: Boundaries
    var zoom: Float64
    var graph: Cells
    var colors: List[UInt32]
    var batch: Studio

    def __init__(out self, book: Studio, slots: List[Int], scale: Float64) raises:
        var fit = boundaries(book,slots,scale)
        var source = fit.resolve()
        self.fit = fit^
        ref layer = book.layers[book.current_layer]
        var positions = List[Int]()
        for slot in slots:
            var index = paint_position(layer.slots,slot)
            if index < 0:
                raise Error("Missing source")
            positions.append(index)
        if len(layer.slots)-positions[0] > STACK_LIMIT:
            raise Error("Select lines nearer the front")
        self.first = positions[0]
        self.positions = positions^
        var graph = Cells(source)
        self.source = source^
        self.zoom = scale
        self.colors = List[UInt32](length=len(graph.loops),fill=0)
        self.graph = graph^
        self.batch = Studio()

    def set_gap(mut self, distance: Int) raises:
        if len(self.batch.marks) or distance < 0:
            raise Error("Apply or reset pending fills first")
        var graph = Cells(self.source,Float64(distance)/self.zoom)
        self.colors = List[UInt32](length=len(graph.loops),fill=0)
        self.graph = graph^

    def paint(mut self, x: Float64, y: Float64, color: UInt32) raises -> Bool:
        if self.fit.uncertain(x,y):
            raise Error("Tap farther inside")
        var cell = self.graph.hit(x,y)
        if cell < 0:
            return False
        if self.colors[cell] == color:
            return True
        var batch = Studio()
        for i in range(len(self.colors)):
            var fill = color if i == cell else self.colors[i]
            if fill:
                if len(batch.marks) >= BEHIND_IMAGES:
                    raise Error("Apply eight areas first")
                batch.append_curve(self.graph.path(i),fill,1,0,record=False,filled=True)
        self.colors[cell] = color
        self.batch = batch^
        return True
