"""Round-trip explicit identity even when geometry and paint are identical."""

from binding import BoundDrawing
from moxi_vector.studio import plain_svg

comptime ROOT = '<svg xmlns="http://www.w3.org/2000/svg" xmlns:i="http://www.inkscape.org/namespaces/inkscape" viewBox="0 0 120 120">'
comptime LAYER = '<g i:groupmode="layer">'
comptime TWIN = ' fill="#223344" d="M5 5C8 12 18 12 20 5L20 20L5 20Z"/>'
comptime A = '<path id="a"' + TWIN
comptime B = '<path id="b"' + TWIN
comptime C = '<path id="c" fill="#665544" d="M40 40L80 40L60 80Z"/>'
comptime SVG = ROOT + LAYER + A + C + '</g>' + LAYER + B + '</g></svg>'


def reject(svg: String, key: String) raises:
    try:
        var d = BoundDrawing.read(svg)
        d.paint(key, 0x010203)
        _ = d.export_svg()
    except:
        return
    raise Error("Expected rejection")


def bare(svg: String) raises -> String:
    var d = BoundDrawing.read(svg)
    return plain_svg(d.doc.studio, d.doc.width, d.doc.height)


def main() raises:
    var source = String(SVG)
    var d = BoundDrawing.read(source)
    assert len(d.doc.studio.layers) == 2
    assert d.slot("a") == 0 and d.slot("c") == 1 and d.slot("b") == 2
    d.move_layer("a", 1)
    var moved = d.export_svg()
    var reopened = BoundDrawing.read(moved)
    assert reopened.slot("b") == 0 and reopened.slot("a") == 1 and reopened.slot("c") == 2
    reopened.paint("a", 0xABCDEF)
    var final = BoundDrawing.read(reopened.export_svg())
    assert final.doc.studio.path_paint(0).color == 0x223344FF
    assert final.doc.studio.path_paint(1).color == 0xABCDEFFF
    assert final.doc.studio.path_paint(2).color == 0x665544FF
    final.paint("a", 0x223344)
    final.move_layer("a", 0)
    assert bare(final.export_svg()) == bare(source)

    # With no IDs, swapping two identical twins leaves exactly the same file.
    var twins = String(ROOT, A, B, "</svg>")
    assert bare(twins) == bare(String(ROOT, B, A, "</svg>"))
    reject(bare(twins), "a")
    reject(String(ROOT, B, "</svg>"), "a")
    reject(String(ROOT, A, A, "</svg>"), "a")
    reject(String(ROOT, A, "<path", TWIN, "</svg>"), "a")
    reject(String(ROOT, A, '<use href="#a"/></svg>'), "a")
    reject(twins.replace('id="a"', 'id="layer1"'), "layer1")
    # An explicitly named copy is independent, regardless of its geometry.
    var copy = BoundDrawing.read(String(ROOT, A, B, '<path id="copy"', TWIN, '</svg>'))
    copy.paint("copy", 0x001122)
    var restored = BoundDrawing.read(copy.export_svg())
    assert restored.doc.studio.path_paint(0).color == 0x223344FF
    assert restored.doc.studio.path_paint(2).color == 0x001122FF
    print("Passed bound fills, twin paths, layer move, reopen and identity loss checks")
