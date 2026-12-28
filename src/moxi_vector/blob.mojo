"""Build one silhouette from adjacent opaque fills. Lookup never walks the layer."""
from .bezier import BezierPath, bezier_bounds
from .boolean import BooleanOp, MAX_BOOLEAN_INPUT, _region
from .curve_mix import CurveSources
from .studio import Studio


def blob_target(book: Studio) -> Int:
    if book.color & 255 != 255 or not book.editable(book.current_layer):
        return -1
    ref slots = book.layers[book.current_layer].slots
    if not len(slots):
        return -1
    var slot = slots[len(slots)-1]
    ref mark = book.marks[slot]
    var row = Int(mark.curve)
    if (row < 0 or mark.hidden or not mark.filled or mark.color != book.color
            or book.curve_info[row].outline or book.gradients.get(row).end):
        return -1
    ref path = book.curves[row]
    if not path.closed or path.compound() or path.count()+2 > MAX_BOOLEAN_INPUT:
        return -1
    return slot


def merge_blob(book: Studio, slot: Int, stroke: BezierPath) raises -> BezierPath:
    if slot < 0 or slot != blob_target(book) or not stroke.closed or stroke.compound():
        raise Error("Draw over an adjacent matching fill")
    ref source = book.curves[Int(book.marks[slot].curve)]
    if (source.count()+stroke.count() > MAX_BOOLEAN_INPUT
            or not book.bounds(slot).overlaps(bezier_bounds(stroke))):
        raise Error("Keep as a separate fill")
    var d = book.offset(slot)
    var sources = CurveSources()
    var graph = sources.trace(source,stroke,-d.x,-d.y)
    var proxy = BezierPath()
    _ = _region(graph,BooleanOp.UNION,proxy,retain=True,skip_unchanged=True)
    if not proxy.count():
        # A stroke already inside the opaque fill is a successful no-op.
        return proxy^
    var path = sources.restore(proxy)
    # A union with several boundaries either leaves islands or creates a
    # hole. Keep both objects editable instead of ending the brush sequence.
    if path.compound():
        raise Error("Keep both shapes")
    path.even_odd = source.even_odd
    return path^
