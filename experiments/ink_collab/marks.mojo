"""One shared, append-only drawing layer. Local ymo history owns Undo/Redo."""

from moxi_vector.archive import encode_mark, decode_mark
from moxi_vector.studio import Studio, Mark, LayerStyle
from ymo.any import any_bytes, any_bytes_data
from ymo.doc import Doc, manager, undo as undo_local, redo as redo_local


comptime ROOT = "ink.strokes"


def _check(mark: Mark) raises:
    if mark.filled or mark.hidden or mark.curve >= 0 or mark.placement >= 0 or (mark.color & 255) != 255:
        raise Error("Expected one visible, untransformed opaque freehand mark")


struct Strokes(Movable):
    var _doc: Doc
    # Local view invalidation only. Equal revisions on different sessions
    # have no relationship. Every mutation, even a duplicate, invalidates.
    var revision: Int

    def __init__(out self, client: Int) raises:
        self.revision = 0
        self._doc = Doc(client, ROOT, "array")
        manager(self._doc, capture_timeout_ms=0)

    @no_inline
    def append(mut self, stroke: Mark) raises:
        _check(stroke)
        self.revision += 1
        self._doc.array_push([any_bytes(encode_mark(stroke))])

    @no_inline
    def receive(mut self, data: List[UInt8]) raises:
        self.revision += 1
        self._doc.apply_update(data, "peer")

    def update(self) raises -> List[UInt8]:
        return self._doc.encode_update()

    @no_inline
    def undo(mut self) raises:
        self.revision += 1
        undo_local(self._doc)

    @no_inline
    def redo(mut self) raises:
        self.revision += 1
        redo_local(self._doc)

    @no_inline
    def project(self, var base: Studio) raises -> Studio:
        """Consume a fresh local base. Publish the replacement only on success."""
        var layer = len(base.layers)
        if not base.change_layer(layer, LayerStyle(True, False, 100)):
            raise Error("Cannot create drawing layer")
        var entries = self._doc.array_slice()
        for entry in entries:
            var stroke = decode_mark(any_bytes_data(entry.value))
            _check(stroke)
            stroke.layer = layer
            base.append_mark(stroke^)
        return base^
