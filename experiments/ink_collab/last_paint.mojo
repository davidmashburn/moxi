"""Remember one local paint per wing in this opening of one peer window."""

from std.collections import List
from replica import DEFAULT_RGB, LEFT_WING, RIGHT_WING
from session import Editor


@fieldwise_init
struct _Slot(ImplicitlyCopyable):
    var rgb: Int
    # The local version while watching, then the exact replacement while offered.
    var version: String
    var offered: Bool


struct LastPaint(Movable):
    var revision: Int
    var _slots: List[_Slot]

    def __init__(out self):
        self.revision = 0
        self._slots = [_Slot(DEFAULT_RGB, "", False), _Slot(DEFAULT_RGB, "", False)]

    def available(self, wing: Int) -> Bool:
        return (wing == LEFT_WING or wing == RIGHT_WING) and self._slots[wing].offered

    def color(self, wing: Int) -> Int:
        return self._slots[wing].rgb if self.available(wing) else DEFAULT_RGB

    def forget(mut self, wing: Int):
        if wing != LEFT_WING and wing != RIGHT_WING:
            return
        if self.available(wing):
            self.revision += 1
        self._slots[wing] = _Slot(DEFAULT_RGB, "", False)

    def observe_local(mut self, editor: Editor, wing: Int) raises:
        # Call only after a successful local paint or accepted suggestion.
        var rgb = editor.replica.color(wing)
        var version = editor.replica.version(wing)
        self.forget(wing)
        self._slots[wing] = _Slot(rgb, version^, False)

    def observe_remote(mut self, editor: Editor) raises:
        for wing in range(LEFT_WING, RIGHT_WING + 1):
            var slot = self._slots[wing]
            if not slot.version:
                continue
            var current = editor.replica.version(wing)
            if current == slot.version:
                continue
            # Each memory gets at most one offer. A new version of the
            # same color consumes it too, even if the RGB later changes.
            if slot.offered or editor.replica.color(wing) == slot.rgb:
                self.forget(wing)
            else:
                self._slots[wing] = _Slot(slot.rgb, current^, True)
                self.revision += 1

    def reapply(
        mut self, mut editor: Editor, wing: Int, shown_revision: Int
    ) raises -> Bool:
        if shown_revision != self.revision or not self.available(wing):
            return False
        var slot = self._slots[wing]
        if slot.version != editor.replica.version(wing):
            self.forget(wing)
            return False
        if not editor.paint(wing, slot.rgb):
            return False
        self.observe_local(editor, wing)
        return True
