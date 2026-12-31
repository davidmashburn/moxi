"""Keep explicit SVG path IDs alongside Ink slots for a bounded edit."""

from moxi_vector.drawing_svg import DrawingSvgDocument
from moxi_vector.studio import plain_svg
from moxi_vector.svg_document import read_ordinary
from moxi_vector.svg_markup import Markup
from moth import SvgSource


def _path_ids(svg: String) raises -> List[String]:
    # read_ordinary validates nesting, namespace and global ID uniqueness.
    # Limit the source language to one filled mark per path in source order.
    var parser = Markup(SvgSource(svg, 0))
    var ids = List[String]()
    while True:
        _ = parser.space()
        if parser.c < 0:
            return ids^
        parser.take(60)  # <
        if parser.c == 47:  # /
            parser.advance()
            _ = parser.name()
            _ = parser.space()
            parser.take(62)
            continue
        var tag = parser.name()
        if tag != "svg" and tag != "g" and tag != "path":
            raise Error("Bindings require only svg, g and path elements")
        var attrs = parser.attributes()
        for key in attrs.keys:
            if key == "style" or key.startswith("stroke") or key == "clip-path":
                raise Error("Bindings require simple path fills")
        if tag == "path":
            var key = attrs.get("id")
            if not 1 <= key.byte_length() <= 128:
                raise Error("Missing or oversized path id")
            # IDs are inserted into double-quoted attributes on export.
            for byte in key.as_bytes():
                var c = Int(byte)
                if not (65 <= c <= 90 or 97 <= c <= 122 or 48 <= c <= 57
                        or c == 45 or c == 95 or c == 46):
                    raise Error("Unsupported path id")
            ids.append(key^)
        if parser.c == 47:
            parser.advance()
        parser.take(62)


@fieldwise_init
struct BoundDrawing(Movable):
    """Slot sidecar scoped to one import. Only paint and layer order may change."""

    var doc: DrawingSvgDocument
    var ids: List[String]

    @staticmethod
    def read(svg: String) raises -> Self:
        var doc = read_ordinary(SvgSource(svg, 0))
        var ids = _path_ids(svg)
        if not len(ids) or len(ids) != len(doc.studio.marks):
            raise Error("Expected one mark per named path")
        for slot in range(len(ids)):
            ref mark = doc.studio.marks[slot]
            if mark.curve < 0 or not mark.filled or mark.hidden:
                raise Error("Expected a visible filled path")
            var paint = doc.studio.path_paint(slot)
            if paint.outline or paint.ramp.end:
                raise Error("Expected a solid fill")
        return Self(doc^, ids^)

    def slot(self, key: String) raises -> Int:
        for i in range(len(self.ids)):
            if self.ids[i] == key:
                return i
        raise Error("No path with this id")

    def paint(mut self, key: String, rgb: Int) raises:
        if not 0 <= rgb <= 0xFFFFFF:
            raise Error("Expected a 24-bit fill")
        var index = self.slot(key)
        var paint = self.doc.studio.path_paint(index)
        var color = UInt32(rgb << 8) | (paint.color & 255)
        if color != paint.color:
            paint.color = color
            self.doc.studio.set_path_paint(index, paint)

    def move_layer(mut self, key: String, position: Int) raises:
        var layer = self.doc.studio.marks[self.slot(key)].layer
        if not self.doc.studio.move_layer(layer, position):
            raise Error("Layer move unavailable")

    def export_svg(self) raises -> String:
        # Mirror DrawingSvgProjection._vectors, never the original slot order.
        ref book = self.doc.studio
        var ordered = List[String]()
        if len(self.ids) != len(book.marks):
            raise Error("Path inventory changed")
        for pos in range(len(book.layers)):
            ref layer = book.layers[book.order.at(pos)]
            if not layer.style.visible:
                raise Error("Cannot omit a layer")
            for i in range(len(layer.slots)):
                var slot = layer.slots[i]
                if book.marks[slot].hidden:
                    raise Error("Cannot omit a path")
                ordered.append(self.ids[slot])
        var bare = plain_svg(book, self.doc.width, self.doc.height)
        var result = String()
        var index = 0
        for line in bare.split("\n"):
            if line.startswith("<path "):
                if index >= len(ordered):
                    raise Error("Extra exported path")
                result += String(line).replace("<path ", String('<path id="', ordered[index], '" '))
                index += 1
            else:
                result += line
            if line.byte_length():
                result += "\n"
        if index != len(self.ids):
            raise Error("Path inventory changed during export")
        # Re-read to reject naming collisions with generated layer IDs and
        # changes in the writer's one-path-per-line contract.
        var check = Self.read(result)
        if check.ids != ordered:
            raise Error("Changed path identity during export")
        return result^
