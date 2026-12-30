"""Preview one radius across a set of line corners without changing the point draft."""
from .anchor_set import AnchorSet
from .bezier import BezierPath
from .corners import CornerGrip, CornerStyle, MAX_CORNER_SIZE, corner_grip, trimmed
from .studio import MAX_PATH_KNOTS, Studio, measure_curve


@fieldwise_init
struct CornerSite(ImplicitlyCopyable):
    var source: Int
    var target: Int
    var grip: CornerGrip


struct SelectedCorners(Movable):
    var path: BezierPath
    var chosen: List[Bool]
    var focus: Int
    var sites: List[CornerSite]
    var style: CornerStyle
    var size: Int
    var limited: Int
    var ready: Bool

    def __init__(out self, draft: AnchorSet) raises:
        self.path = BezierPath(MAX_PATH_KNOTS)
        self.chosen = List[Bool]()
        self.focus = 0
        self.sites = List[CornerSite]()
        self.style = CornerStyle.ROUND
        self.size = 16
        self.limited = 0
        self.ready = False
        # Establish the mapping once. Every later preview overwrites the
        # pairs in place without moving a seam, a neighbor or the selection.
        var start = 0
        for i in range(draft.path.count()):
            var k = draft.path._knots[i]
            var end = k.loop != 0
            k.loop = 0
            var at = self.path.count()
            if i == draft.focus:
                self.focus = at
            if draft.chosen[i]:
                var grip = corner_grip(draft.path,i)
                if grip:
                    if draft.path.count()+len(self.sites) >= MAX_PATH_KNOTS:
                        raise Error("Too many points for corners")
                    self.sites.append(CornerSite(i,at,grip.value()))
                    self.path.append_knot(k)
                    self.chosen.append(True)
            self.path.append_knot(k)
            self.chosen.append(draft.chosen[i])
            if end:
                self.path.close_loop(start)
                start = self.path.count()
        if not len(self.sites):
            raise Error("Select corners between straight lines")
        self.path.closed = draft.path.closed
        self.path.even_odd = draft.path.even_odd
        self.path.revision = draft.path.revision

    def preview(mut self, draft: AnchorSet, book: Studio, slot: Int) raises:
        self.ready = False
        self.limited = 0
        if (not 1 <= self.size <= MAX_CORNER_SIZE or
                not CornerStyle.ROUND.value <= self.style.value <= CornerStyle.INVERTED.value):
            raise Error("Invalid corner size or style")
        for site in self.sites:
            var pair = trimmed(draft.path,site.source,self.style,self.size)
            if not pair or not pair.value().start.valid() or not pair.value().stop.valid():
                raise Error("Corner outside the drawing range")
            var last = pair.value().stop
            last.loop = self.path._knots[site.target+1].loop
            self.path._knots[site.target] = pair.value().start
            self.path._knots[site.target+1] = last
            self.limited += Int(pair.value().limited)
        self.path.revision += 1
        var paint = book.path_paint(slot)
        _ = measure_curve(self.path,paint.width,paint.filled,paint.outline)
        self.ready = True

    def accept(mut self, mut draft: AnchorSet):
        if not self.ready:
            return
        self.ready = False
        swap(draft.path,self.path)
        swap(draft.chosen,self.chosen)
        draft.focus = self.focus
        draft.count += len(self.sites)
        draft._basis = draft.path._knots.copy()
        draft.changed = draft.path.count()
