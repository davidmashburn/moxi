"""Color selected line art without modifying the strokes that define it."""
from moxi_vector.cells import Boundaries, Cells
from moxi_vector.faces import Faces, MAX_FACES
from moxi_vector.studio import Studio, MAX_UNDERPAINT, RGB_MASK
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


@fieldwise_init
struct FillPreview(Movable):
    var colors: List[UInt32]
    # Save the old geometry only when a face is added or removed.
    var batch: Optional[Studio]


def matching(colors: List[UInt32], hits: UInt64) -> UInt64:
    """Group only occupied areas. Equal RGB counts even at different opacity."""
    var result: UInt64 = 0
    for i in range(len(colors)):
        var bit = Faces.bit(i)
        if not colors[i] or not (hits & bit) or result & bit:
            continue
        for j in range(len(colors)):
            if colors[j] and (colors[j] & RGB_MASK) == (colors[i] & RGB_MASK):
                result |= Faces.bit(j)
    return result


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

    def paint(mut self, x: Float64, y: Float64, color: UInt32, same: Bool = False) raises -> Bool:
        if self.fit.uncertain(x,y):
            raise Error("Tap farther inside")
        var cell = self.graph.hit(x,y)
        if cell < 0:
            return False
        var prior = Optional[FillPreview]()
        if same and not self.colors[cell]:
            raise Error("Tap a painted area")
        _ = self.stage(Faces.bit(cell),color,prior,same)
        return True

    def sync_colors(mut self):
        # The preview owns a dense row per occupied face, in face order.
        # A plain fill has no stroke, gradient or color-dependent bounds.
        var slot = 0
        for color in self.colors:
            if color:
                self.batch.marks[slot].color = color
                slot += 1

    def restore(mut self, var old: FillPreview):
        if old.batch:
            self.batch = old.batch.take()
        swap(self.colors,old.colors)
        # A sweep may have recolored marks before saving this geometry.
        self.sync_colors()

    def stage(mut self, var mask: UInt64, color: UInt32, mut prior: Optional[FillPreview],
              same: Bool = False) raises -> Bool:
        """Validate any change of geometry before replacing the live preview."""
        if same:
            # Use the original colors throughout a gesture, including after
            # a replacement has merged two formerly distinct color groups.
            mask = matching(prior.value().colors,mask) if prior else matching(self.colors,mask)
        comptime assert MAX_FACES <= MAX_UNDERPAINT
        var changed = False
        var rebuild = False
        for i in range(len(self.colors)):
            if mask & Faces.bit(i) and self.colors[i] != color:
                changed = True
                if not color or not self.colors[i]:
                    rebuild = True
                    break
        if not changed:
            return False
        if not rebuild:
            if not prior:
                prior = FillPreview(self.colors.copy(),None)
            for i in range(len(self.colors)):
                if mask & Faces.bit(i):
                    self.colors[i] = color
            self.sync_colors()
            return True
        var colors = self.colors.copy()
        for i in range(len(colors)):
            if mask & Faces.bit(i):
                colors[i] = color
        var batch = Studio()
        for i in range(len(colors)):
            if colors[i]:
                batch.append_curve(self.graph.path(i),colors[i],1,0,record=False,filled=True)
        swap(self.colors,colors)
        swap(self.batch,batch)
        if not prior:
            prior = FillPreview(colors^,None)
        if not prior.value().batch:
            prior.value().batch = batch^
        return True
