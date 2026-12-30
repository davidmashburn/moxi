"""Layer identity, paint order, bounded edits, history, replay and cache reuse."""
from std.sys import argv
from moxi.compositing import BlendMode
from std.time import perf_counter_ns
from moxi_vector.hit_probe import HitProbe
from moxi_vector.ink import InkVertex
from moxi_vector.snap import SnapCursor
from moxi_vector.studio import LayerStyle, Mark, Studio, MAX_LAYERS
from recovery import Recovery, REORDER_LAYER
import base


def dot(mut book: Studio, layer: Int):
    var points = List[InkVertex]()
    points.append(InkVertex(25,25,8))
    book.append_mark(Mark(points^,0x110000FF+UInt32(layer)*256,layer))


def foreground(book: Studio, expected: Int, snap: Int) raises:
    var hit = HitProbe(book,25,25)
    while not hit.advance(book,1):
        pass
    assert hit.slot == expected
    var cursor = SnapCursor(book,25,25,1)
    while not cursor.advance(book,1):
        pass
    assert cursor.result().slot == snap


def reject(data: List[UInt8]) raises:
    var book = Studio()
    var failed = False
    try:
        _ = base.read_manifest(book,data)
    except:
        failed = True
    assert failed and len(book.layers) == 1 and not book.order.changed(MAX_LAYERS)


def main() raises:
    var plain = LayerStyle(True,False,100)
    var book = Studio()
    dot(book,0)
    for i in range(1,MAX_LAYERS):
        assert book.change_layer(i,plain)
        dot(book,i)
    assert base.manifest(book)[1] == MAX_LAYERS
    var storage = book.marks.storage_identity()
    var generation = book.layers[0].visibility.generation()
    foreground(book,63,63)
    var cursor = SnapCursor(book,25,25,1)
    var checks = 0
    for source in range(MAX_LAYERS):
        for target in range(MAX_LAYERS):
            if source == target:
                assert not book.move_layer(source,target)
                continue
            assert book.move_layer(source,target)
            book.order.validate(MAX_LAYERS)
            for i in range(MAX_LAYERS):
                var id = i
                if i == target:
                    id = source
                elif source <= i < target:
                    id = i+1
                elif target < i <= source:
                    id = i-1
                assert book.order.at(i) == id and book.layers[id].slots[0] == id
                assert Int(book.marks[id].layer) == id
            book.undo()
            assert not book.order.changed(MAX_LAYERS)
            book.redo()
            assert book.order.at(target) == source
            book.undo()
            checks += 1
    assert not cursor.is_current(book)
    assert book.marks.storage_identity() == storage
    assert book.layers[0].visibility.generation() == generation
    assert book.move_layer(0,63)
    foreground(book,0,0)
    assert book.change_layer(0,LayerStyle(True,True,60))
    foreground(book,0,63)
    assert book.change_layer(0,LayerStyle(False,True,60))
    foreground(book,63,63)
    assert book.move_layer(0,12)
    assert not book.can_redo()
    var data = base.manifest(book)
    var reopened = Studio()
    assert base.read_manifest(reopened,data) == 64
    for i in range(MAX_LAYERS):
        assert book.order.at(i) == reopened.order.at(i)
        assert book.layers[i].style == reopened.layers[i].style
    assert reopened.current_layer == 0
    data[7] = data[9]
    reject(data)
    var shade = LayerStyle(False,True,33,BlendMode.LUMINOSITY)
    assert book.change_layer(0,shade)
    data = base.manifest(book)
    assert data[0] == base.BLENDED_MANIFEST
    assert base.read_manifest(reopened,data) == 64
    assert reopened.layers[0].style == shade and reopened.order.at(12) == 0
    data[7+2*MAX_LAYERS] = 16
    reject(data)
    data[7+2*MAX_LAYERS] = 0
    reject(data)
    assert not book.change_layer(0,LayerStyle(True,False,100,BlendMode(-1)))
    book.undo()
    assert book.layers[0].style.mode == BlendMode.NORMAL
    book.redo()
    assert book.layers[0].style == shade
    var small = Studio()
    assert small.change_layer(1,plain)
    assert small.move_layer(0,1)
    data = base.manifest(small)
    data[7] = 255
    reject(data)
    small.undo()
    data = base.manifest(small)
    data[1] |= base.ORDER_FLAG
    data[9] |= 4
    reject(data)
    small.undo()
    assert len(small.layers) == 1
    small.redo()
    small.redo()
    assert small.order.at(0) == 1
    var replay = Recovery()
    replay.has_header = True
    var record = List[UInt8]()
    record.append(REORDER_LAYER)
    record.append(1)
    record.append(1)
    replay.apply(small,record.copy())
    assert small.order.at(0) == 0 and small.current_layer == 1
    var revision = small.revision
    var failed = False
    try:
        replay.apply(small,record^)
    except:
        failed = True
    assert failed and small.revision == revision
    assert not small.move_layer(0,-1) and not small.move_layer(2,0) and not small.move_layer(1,2)
    print("Layer order passed",checks,"moves plus history, picking, snapping and replay")
    if len(argv()) > 1 and argv()[1] == "--many":
        while len(book.marks) < 1000000:
            dot(book,1)
        storage = book.marks.storage_identity()
        generation = book.layers[1].visibility.generation()
        var t = perf_counter_ns()
        for i in range(10000):
            assert book.move_layer(1,63 if i%2 == 0 else 0)
        var ns = perf_counter_ns()-t
        assert book.marks.storage_identity() == storage
        assert book.layers[1].visibility.generation() == generation
        print("1M marks, 10000 moves total ns",ns)
