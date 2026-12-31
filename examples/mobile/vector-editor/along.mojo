"""One measured guide and an ordered, rigid motif. Only the copies are saved."""
from std.math import atan2
from moxi_vector.studio import Studio, MAX_DOCUMENT_KNOTS, MAX_DRAWING_MARKS, MAX_PATH_KNOTS
from moxi_vector.arrange import Alignment, span
from moxi_vector.visibility import InkBounds
from moxi_vector.guide import PathMeasure
from moxi_vector.affine import Affine, WidthPolicy
from transform import selection_bounds, stage_transform, TransformLimits

comptime MIN_SPACING = 10
comptime MAX_SELECTION = 64
comptime MAX_COPIES = 64
comptime MAX_MARKS = 256
comptime MAX_SOURCE = 4096
comptime MAX_GEOMETRY = 32768


def candidates(book: Studio, slots: List[Int]) raises -> List[Int]:
    if not 2 <= len(slots) <= MAX_SELECTION:
        raise Error("Select a guide and a motif")
    _ = selection_bounds(book,slots,TransformLimits(MAX_SELECTION,MAX_SOURCE+MAX_PATH_KNOTS),replacing=True)
    var result = List[Int]()
    for closed in range(2):
        for slot in slots:
            var row = Int(book.marks[slot].curve)
            if row >= 0 and not book.curves[row].compound() and book.curves[row].closed == Bool(closed):
                result.append(slot)
    if not len(result):
        raise Error("Include a continuous path")
    return result^


struct Along(Movable):
    var guide: PathMeasure
    var motif: List[Int]
    var bounds: InkBounds
    var x: Float64
    var y: Float64
    var spacing: Int
    var shift: Int
    var cost: Int
    var limit: Int

    def __init__(out self, book: Studio, slots: List[Int], guide: Int) raises:
        if guide not in candidates(book,slots):
            raise Error("Invalid guide")
        var row = Int(book.marks[guide].curve)
        var offset = book.offset(guide)
        self.guide = PathMeasure(book.curves[row],offset.x,offset.y)
        self.motif = List[Int]()
        self.spacing = 100
        self.shift = 0
        self.cost = 0
        var knots = 0
        for slot in slots:
            if slot == guide:
                continue
            self.motif.append(slot)
            ref mark = book.marks[slot]
            if mark.curve >= 0:
                var n = book.curves[Int(mark.curve)].count()
                knots += n
                self.cost += n
            else:
                self.cost += len(mark.points)
        var box = selection_bounds(book,self.motif,TransformLimits(MAX_SELECTION,MAX_SOURCE))
        self.bounds = box
        self.x = span(box,False).center()
        self.y = span(box,True).center()
        self.limit = min(MAX_COPIES,MAX_GEOMETRY//self.cost)
        self.limit = min(self.limit,min(MAX_MARKS,MAX_DRAWING_MARKS-len(book.marks))//len(self.motif))
        if knots:
            self.limit = min(self.limit,(MAX_DOCUMENT_KNOTS-book.curve_knots_used)//knots)
        if self.limit < 2:
            raise Error("No room for the motif")

    def attach(mut self, horizontal: Alignment, vertical: Alignment) raises:
        """Rotate and scale the entire motif around this unrotated bounds point."""
        for axis in [horizontal,vertical]:
            if axis != Alignment.START and axis != Alignment.CENTER and axis != Alignment.END:
                raise Error("Choose an edge or the center")
        self.x = span(self.bounds,False).anchor(horizontal)
        self.y = span(self.bounds,True).anchor(vertical)

    def max_shift(self, spacing: Int) -> Int:
        return 100 if self.guide.closed else 100-spacing

    def distribute(mut self, spacing: Int, shift: Int) raises:
        """Percent of normal step and percent of guide length, respectively."""
        if not MIN_SPACING <= spacing <= 100 or not 0 <= shift <= self.max_shift(spacing):
            raise Error("Repeats must fit the guide")
        self.spacing = spacing
        self.shift = shift

    def placement(self, i: Int, count: Int, turn: Bool, angle: Float64, scale: Float64) raises -> Affine:
        if not 0 <= i < count or not 2 <= count <= self.limit:
            raise Error("Invalid repeat position")
        var divisions = count if self.guide.closed else count-1
        # Keep seam and endpoint decisions exact before sampling the curve.
        var position = self.shift*divisions+self.spacing*i
        var whole = 100*divisions
        if self.guide.closed and position >= whole:
            position -= whole
        var d = self.guide.length*(Float64(position)/Float64(whole))
        var p = self.guide.at(d)
        var degrees = angle
        if turn:
            var step = self.guide.length*(Float64(self.spacing)/Float64(whole))
            var t = self.guide.direction(d,min(Float64(0.5),step/4))
            degrees += atan2(t.y,t.x)*(180/3.141592653589793)
        return Affine(degrees,scale,self.x,self.y,WidthPolicy.SCALE,p.x-self.x,p.y-self.y)

    def stage(self, book: Studio, count: Int, turn: Bool = True,
              angle: Float64 = 0, scale: Float64 = 1) raises -> Studio:
        if not 2 <= count <= self.limit:
            raise Error("Repeat exceeds budget")
        var batch = Studio()
        for i in range(count):
            var t = self.placement(i,count,turn,angle,scale)
            # A source centered on a placement still contributes its copy.
            var part = stage_transform(book,self.motif,t,TransformLimits(MAX_SELECTION,MAX_GEOMETRY),
                                       allow_identity=True)
            if count*self.cost+batch.curve_samples_used+part.curve_samples_used > MAX_GEOMETRY:
                raise Error("Repeat exceeds sampling budget")
            batch.append_group(part^,0)
        return batch^
