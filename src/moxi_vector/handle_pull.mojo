"""Rotate and stretch selected cubic handles around their own anchors."""
from .anchor_set import AnchorSet
from .bezier import BezierKnot
from .studio import Studio, measure_curve


@fieldwise_init
struct HandleScope(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime SINGLE = Self(0)
    comptime SIDE = Self(1)
    comptime BOTH = Self(2)


@fieldwise_init
struct Grip(ImplicitlyCopyable, Equatable):
    var knot: Int
    var incoming: Bool


@fieldwise_init
struct _Origin(ImplicitlyCopyable):
    var index: Int
    var k: BezierKnot
    var left: Bool
    var right: Bool


struct HandlePull(Movable):
    var grip: Grip
    var ux: Float64
    var uy: Float64
    var before: List[_Origin]

    def __init__(out self, draft: AnchorSet, g: Grip, scope: HandleScope) raises:
        if (not draft.path.uses_handle(g.knot,g.incoming) or not draft.chosen[g.knot]
                or (scope != HandleScope.SINGLE and scope != HandleScope.SIDE and scope != HandleScope.BOTH)):
            raise Error("Choose a cubic handle")
        var k = draft.path._knots[g.knot]
        self.grip = g
        self.ux = (k.in_x if g.incoming else k.out_x)-k.x
        self.uy = (k.in_y if g.incoming else k.out_y)-k.y
        if self.ux*self.ux+self.uy*self.uy < 1e-24:
            raise Error("Retracted handle")
        self.before = List[_Origin](capacity=1 if scope == HandleScope.SINGLE else draft.count)
        if scope == HandleScope.SINGLE:
            self.before.append(_Origin(g.knot,k,g.incoming,not g.incoming))
            return
        for i in range(draft.path.count()):
            if draft.chosen[i]:
                var left = (g.incoming or scope == HandleScope.BOTH) and draft.path.uses_handle(i,True)
                var right = (not g.incoming or scope == HandleScope.BOTH) and draft.path.uses_handle(i,False)
                if left or right:
                    self.before.append(_Origin(i,draft.path._knots[i],left,right))

    def restore(self, mut draft: AnchorSet):
        for item in self.before:
            draft.path._knots[item.index] = item.k
        draft.path.revision += 1

    def preview(self, mut draft: AnchorSet, dx: Float64, dy: Float64) raises:
        if dx == 0 and dy == 0:
            self.restore(draft)
            return
        # Resolve the new control vector in the old vector's orthogonal
        # basis. The same two coefficients apply in every knot's frame.
        var norm = self.ux*self.ux+self.uy*self.uy
        var a = 1+(dx*self.ux+dy*self.uy)/norm
        var b = (dy*self.ux-dx*self.uy)/norm
        for item in self.before:
            var k = item.k
            if item.left:
                if item.index == self.grip.knot and self.grip.incoming:
                    k.in_x += dx
                    k.in_y += dy
                else:
                    var x = k.in_x-k.x
                    var y = k.in_y-k.y
                    k.in_x = k.x+(a*x-b*y)
                    k.in_y = k.y+(b*x+a*y)
            if item.right:
                if item.index == self.grip.knot and not self.grip.incoming:
                    k.out_x += dx
                    k.out_y += dy
                else:
                    var x = k.out_x-k.x
                    var y = k.out_y-k.y
                    k.out_x = k.x+(a*x-b*y)
                    k.out_y = k.y+(b*x+a*y)
            if not k.valid():
                self.restore(draft)
                raise Error("Handle outside the drawing range")
            draft.path._knots[item.index] = k
        draft.path.revision += 1

    def finish(self, mut draft: AnchorSet, book: Studio, slot: Int) raises:
        try:
            var paint = book.path_paint(slot)
            _ = measure_curve(draft.path,paint.width,paint.filled,paint.outline)
        except:
            self.restore(draft)
            raise Error("Invalid handle edit")
        draft._basis = draft.path._knots.copy()
        draft.recount(book.curves[Int(book.marks[slot].curve)])
