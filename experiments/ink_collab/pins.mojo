"""Two private left-wing swatches scoped to one editor's current session."""

from replica import LEFT_WING, RIGHT_WING
from session import Editor, NO_REQUEST


@fieldwise_init
struct Pin(ImplicitlyCopyable):
    """Snapshot of the proposal that was pinned, never an approval."""

    var id: Int
    var rgb: Int
    var paired: Bool
    var left: Int
    var right: Int
    var left_version: String
    var right_version: String

    def changed(self, editor: Editor) raises -> Bool:
        if self.id == NO_REQUEST:
            return False
        if editor.replica.version(LEFT_WING) != self.left_version:
            return True
        return self.paired and editor.replica.version(RIGHT_WING) != self.right_version


struct Pins(Movable):
    var revision: Int
    var _first: Pin
    var _second: Pin

    def __init__(out self):
        self.revision = 0
        self._first = Pin(NO_REQUEST, 0, False, -1, -1, "", "")
        self._second = self._first

    def at(self, index: Int) raises -> Pin:
        if index == 0:
            return self._first
        if index == 1:
            return self._second
        raise Error("Expected pin slot 0 or 1")

    def store(mut self, editor: Editor) raises -> Bool:
        var id = editor.pending
        if (id == NO_REQUEST or id == self._first.id or id == self._second.id
                or editor.target != LEFT_WING or editor.stale()):
            return False
        # A paired request is still fresh, so the right version and color
        # are the ones the assistant saw. An unpaired request didn't read it.
        var right = editor.replica.color(RIGHT_WING) if editor.paired else -1
        var pin = Pin(id, editor.suggested, editor.paired, editor.observed, right,
                      editor._basis, editor._other_basis)
        if self.revision % 2 == 0:
            self._first = pin^
        else:
            self._second = pin^
        self.revision += 1
        return True

    @no_inline
    def recall(self, mut editor: Editor, index: Int, shown_revision: Int,
               shown_request: Int) raises -> Bool:
        """Request another review of this exact RGB against the current drawing."""
        if (index < 0 or index > 1 or shown_revision != self.revision
                or shown_request != editor.pending):
            return False
        var pin = self.at(index)
        if pin.id == NO_REQUEST or pin.rgb == editor.replica.color(LEFT_WING):
            return False

        return editor.propose(
            LEFT_WING, pin.rgb, paired=pin.paired, replacing=shown_request
        ) != NO_REQUEST
