"""A canvas-only host for Moxi's native structural editor."""
from moxi import ColumnView, Rect
from moxi.component import Component
from moxi.event import Event
from moxi.style import Color, default_label_style, default_surface_style
from moxi_math import MathEditor, MathCommand, MathPosition
from moxi_math.view import MATH_CANVAS, MATH_COMMAND_BASE, _item
from replica import INITIAL, LEFT, STRIDE, publish, history, refresh
from moxi_math import MathDocument, MathKind
from ymo.doc import Doc

comptime LINK = 3001
comptime BACK = 3002
comptime FORWARD = 3003
comptime IDLE = -1
comptime MAX_ZOOM = Float32(1.65)
comptime PEER_INK = 5
comptime FILL = 1
comptime OUTLINE = 2


struct Panel(Component):
    var editor: MathEditor
    var author: Int
    var connected: Bool
    var peer_open: Bool
    var conflict: Bool
    var requested: Int
    var undoable: Bool
    var redoable: Bool

    def __init__(out self, author: Int) raises:
        var editor = MathEditor(INITIAL)
        editor.zoom = MAX_ZOOM
        editor.state.document.next_id = author * STRIDE
        self.editor = editor^
        self.author = author
        self.connected = True
        self.peer_open = True
        self.conflict = False
        self.requested = IDLE
        self.undoable = False
        self.redoable = False
        self.focus_slot(0 if author == LEFT else 1)
        self.editor.state.status = ""

    def set_connection(mut self, live: Bool, conflict: Bool = False):
        self.connected = live
        self.conflict = conflict

    def set_controls(mut self, peer_open: Bool, undoable: Bool, redoable: Bool):
        self.peer_open = peer_open
        self.undoable = undoable
        self.redoable = redoable

    def take_request(mut self) -> Int:
        var result = self.requested
        self.requested = IDLE
        return result

    def focus_slot(mut self, slot: Int):
        ref state = self.editor.state
        var root = state.document.root
        var index = state.document.nodes[root].children[slot]
        state.focus(index)

    def revision(self) -> Int:
        return self.editor.state.document.revision

    def notation(self) -> String:
        return self.editor.state.document.text()

    def apply_tree(mut self, tree: MathDocument):
        refresh(self.editor.state, tree)

    def busy(self) -> Bool:
        return self.editor.pointer_down or self.editor.state.composition != ""

    def edit(mut self, mut doc: Doc, request: Int, before: Int) raises -> Bool:
        ref state = self.editor.state
        if request != IDLE:
            state.focused = True
        if request == BACK or request == FORWARD:
            if state.composition == "" and history(doc, state, request == FORWARD):
                state.status = "Redid your change" if request == FORWARD else "Undid your change"
                return True
        elif before != state.document.revision:
            # Snapshot history would also revert remote changes.
            state.undo_stack.clear()
            state.redo_stack.clear()
            if publish(doc, state.document):
                state.status = ""
                return True
        return False

    def shortcut(self, event: Event) -> Int:
        var command = self.editor.keymap.resolve(event.key, event.modifiers)
        if command == MathCommand.UNDO:
            return BACK
        if command == MathCommand.REDO:
            return FORWARD
        return IDLE

    def route(mut self, event: Event) raises -> Bool:
        return self.editor.route(event)

    def prepare(mut self, view: ColumnView) raises:
        self.editor.prepare(view)
        ref editor = self.editor
        var fit = (editor.viewport.height - 12) / max(Float32(1), editor.layout.snapshot.height)
        var zoom = max(Float32(0.4), min(MAX_ZOOM, fit))
        if zoom != editor.zoom:
            editor.zoom = zoom
            editor.prepare(view)

    def __init__(out self, *, copy: Self):
        self.editor = copy.editor
        self.author = copy.author
        self.connected = copy.connected
        self.peer_open = copy.peer_open
        self.conflict = copy.conflict
        self.requested = copy.requested
        self.undoable = copy.undoable
        self.redoable = copy.redoable

    def build(self, bounds: Rect) -> ColumnView:
        var v = ColumnView(bounds, 18, 8)
        v.set_surface_style(default_surface_style())
        var heading = default_label_style()
        heading.font_size = 24
        var mine = String("Alice" if self.author == LEFT else "Bob")
        var other = String("Bob" if self.author == LEFT else "Alice")
        v.add_label_styled(1, mine + "   ·   Shared equation", 34, heading)
        var detail = default_label_style()
        detail.font_size = 14
        detail.text = Color(0.57, 0.85, 0.78, 1)
        var status = String("Live    /    Your cursor is blue. ", other, "’s is orange.")
        if not self.peer_open:
            status = other + " closed the other window."
        elif self.conflict:
            status = "Incompatible structures. Undo an edit, then reconnect."
        elif not self.connected:
            status = "Paused    /    Edit independently, then reconnect to merge."
        v.add_label_styled(2, status, 22, detail)
        var tools = v.add_grid(3, 76, 4, 0, 6)
        var commands = [MathCommand.FRACTION, MathCommand.ROOT, MathCommand.SUPER, MathCommand.SUB,
                        MathCommand.GROUP, MathCommand.MATRIX, MathCommand.SUM, MathCommand.INTEGRAL]
        var labels: List[String] = ["Fraction", "Root", "Superscript", "Subscript", "Group", "Matrix", "Sum", "Integral"]
        for i in range(len(commands)):
            v.add_button_to(tools, MATH_COMMAND_BASE + commands[i].value, labels[i], 34)
        v.add_canvas(MATH_CANVAS, "", max(Float32(80), bounds.height - 296))
        var actions = v.add_row(4, 0, 36, 0, 8)
        v.add_button_to(actions, BACK, "Undo mine", 36)
        v.add_button_to(actions, FORWARD, "Redo mine", 36)
        v.add_button_to(actions, LINK, "Pause sync" if self.connected else "Reconnect", 36)
        v.set_enabled(BACK, self.undoable)
        v.set_enabled(FORWARD, self.redoable)
        v.set_enabled(LINK, self.peer_open)
        detail.text = Color(0.72, 0.79, 0.88, 1)
        v.add_label_styled(5, "Click to type    ·    Tab visits blanks    ·    ⌘. selects a structure", 22, detail)
        var hint = self.editor.state.status
        if not self.connected and self.peer_open and not self.conflict:
            hint = "Use different slots. Concurrent edits to one token keep one version."
        elif self.editor.state.ancestor(MathKind.MATRIX) >= 0:
            hint = "Matrix    ·    ⌘Return adds a row    ·    ⌘, adds a column"
        elif hint == "":
            hint = "⌘Z undoes your last change    ·    ⇧⌘Z redoes it"
        v.add_label_styled(6, hint, 22, detail)
        v.set_clip_to_bounds()
        return v^

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        if event.is_activation() and (event.target == LINK or event.target == BACK or event.target == FORWARD):
            self.requested = event.target
            return True
        return self.editor.update(event, view)

    def present(self, remote: Panel):
        ref other = remote.editor.state
        var peer = other.caret
        var selected = other.selected
        self.editor.begin_presentation()
        if self.connected and self.peer_open and self.editor.state.document.find_id(peer.id) >= 0:
            ref snapshot = self.editor.layout.snapshot
            var caret = snapshot.caret(peer)
            if selected >= 0:
                var box = snapshot.bounds(selected)
                _item(OUTLINE, 0, box.x-2, box.y-2, box.width+4, box.height+4, PEER_INK)
            elif other.has_range_selection():
                for span in other.range_spans():
                    if span.whole:
                        var box = snapshot.bounds(span.id)
                        _item(OUTLINE, 0, box.x-2, box.y-2, box.width+4, box.height+4, PEER_INK)
                    else:
                        var start = snapshot.caret(MathPosition(span.id, span.start))
                        var end = snapshot.caret(MathPosition(span.id, span.end))
                        _item(OUTLINE, 0, min(start.x, end.x), end.y, abs(end.x-start.x), end.height, PEER_INK)
            var x = caret.x - 2 if peer.offset == 0 else caret.x + 2
            _item(FILL, 0, x, caret.y, 1.6, caret.height, PEER_INK)
            _item(FILL, 0, x, caret.y, 5, 2, PEER_INK)
        self.editor.end_presentation()
