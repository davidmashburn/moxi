"""Two offline editors and a scripted suggestion, all on one event loop."""

from std.time import perf_counter_ns
from pins import Pins
from session import Editor, exchange, APPLIED, STALE, NO_REQUEST
from replica import LEFT_WING, RIGHT_WING, DEFAULT_RGB

comptime A_LEFT = 101
comptime A_RIGHT = 102
comptime A_UNDO = 103
comptime B_LEFT = 104
comptime B_RIGHT = 105
comptime B_UNDO = 106
comptime LINK = 107
comptime SUGGEST = 108
comptime CONFIRM = 109
comptime DISCARD = 110
comptime REFRESH = 111
comptime RESTORE_LEFT = 112
comptime RESTORE_RIGHT = 113
comptime KEEP = 114
comptime PAIR = 115
comptime PREVIEW = 116
comptime PIN = 117
comptime FIRST_PIN = 118
comptime SECOND_PIN = 119

comptime TEAL = 0x168A88
comptime IRIS = 0x8657CD
comptime CORAL = 0xEF645D


def color_name(rgb: Int) -> String:
    if rgb == TEAL:
        return "teal"
    if rgb == IRIS:
        return "violet"
    if rgb == CORAL:
        return "coral"
    return "gold"


def _suggest(left: Int, right: Optional[Int] = None) -> Int:
    """The local helper receives only the approved RGB values."""
    var rgb = CORAL
    if right:
        var other = right.value()
        rgb = TEAL if other == IRIS else (IRIS if other == DEFAULT_RGB else CORAL)
    if left == rgb:
        return IRIS if left == CORAL else CORAL
    return rgb


def _paint(mut editor: Editor, target: Int, rgb: Int) raises:
    var next_color = DEFAULT_RGB if editor.replica.color(target) == rgb else rgb
    if not editor.paint(target, next_color):
        raise Error("Paint unavailable")


struct Choice(Copyable):
    """One lost offline color. Only valid against the exact merged winner."""

    var base: String
    var winner: String
    var rgb: Int
    var by_a: Bool
    var available: Bool

    def __init__(out self):
        self.base = ""
        self.winner = ""
        self.rgb = DEFAULT_RGB
        self.by_a = False
        self.available = False

    def observe(mut self, a: Editor, b: Editor, wing: Int) raises:
        var first = a.replica.version(wing)
        var second = b.replica.version(wing)
        if self.available and (first != self.winner or second != self.winner):
            self.available = False
        if first == self.base or second == self.base:
            return
        var left = a.replica.color(wing)
        var right = b.replica.color(wing)
        if left != right:
            # Keep A's candidate until we can inspect the actual winner.
            self.available = True
            self.winner = ""
            self.rgb = left
            self.by_a = True

    def finish(mut self, editor: Editor, wing: Int, b_color: Int) raises:
        self.base = editor.replica.version(wing)
        if not self.available:
            return
        if self.winner:
            self.available = self.winner == self.base
        else:
            self.winner = self.base
            if editor.replica.color(wing) == self.rgb:
                self.by_a = False
                self.rgb = b_color

    def apply(self, mut a: Editor, mut b: Editor, wing: Int) raises -> Bool:
        if not self.available or self.winner != a.replica.version(wing) or self.winner != b.replica.version(wing):
            return False
        if self.by_a:
            return a.paint(wing, self.rgb)
        return b.paint(wing, self.rgb)


struct Workspace(Movable):
    var a: Editor
    var b: Editor
    var connected: Bool
    var status: String
    var left: Choice
    var right: Choice
    var generation: Int
    var exchange_ns: Int
    var preview: Bool
    var pins: Pins

    def __init__(out self) raises:
        self.a = Editor(1)
        self.b = Editor(2)
        self.connected = False
        self.left = Choice()
        self.right = Choice()
        self.pins = Pins()
        self.preview = False
        self.generation = 0
        self.exchange_ns = 0
        self.status = "Paint a different wing in each copy, then connect to share both edits."

    def choosing(self) -> Bool:
        return self.connected and (self.left.available or self.right.available)

    @no_inline
    def dispatch(mut self, action: Int, shown_request: Int, generation: Int,
                 pin_revision: Int = -1) raises:
        self.exchange_ns = 0
        if action == PIN:
            if (pin_revision == self.pins.revision and shown_request == self.a.pending
                    and self.pins.store(self.a)):
                self.status = "Pinned for this window only."
            return
        if action == FIRST_PIN or action == SECOND_PIN:
            var index = 0 if action == FIRST_PIN else 1
            if self.pins.recall(self.a, index, pin_revision, shown_request):
                self.preview = True
                self.status = "Reviewing a pinned color in A."
            return
        if action == LINK:
            self.connected = not self.connected
            self.status = "Both copies are in sync." if self.connected else "Edits will stay local until you reconnect."
            self.generation += 1
        elif action == RESTORE_LEFT or action == RESTORE_RIGHT or action == KEEP:
            if not self.choosing() or generation != self.generation:
                return
            if action == KEEP:
                self.left.available = False
                self.right.available = False
                self.status = "Kept the merged colors."
            else:
                if action == RESTORE_LEFT:
                    if not self.left.apply(self.a, self.b, LEFT_WING):
                        return
                elif not self.right.apply(self.a, self.b, RIGHT_WING):
                    return
                self.status = "Restored the other color as a new edit."
        elif action == PREVIEW:
            if shown_request == NO_REQUEST or shown_request != self.a.pending or self.a.stale():
                return
            self.preview = not self.preview
            self.status = ("Private preview. No edits shared." if self.preview
                           else "Showing both committed drawings.")
            return
        elif action == PAIR or action == SUGGEST or action == REFRESH:
            var paired = action == PAIR or (action == REFRESH and self.a.paired)
            if shown_request != self.a.pending:
                return
            if action == REFRESH:
                if not self.a.stale():
                    return
            elif self.a.pending != NO_REQUEST:
                return
            # This click allows only the requested local read. Refresh
            # reuses the prior scope and replaces the review only on success.
            if not self.a._policy.allow_release(LEFT_WING, paired, True):
                self.status = "The helper cannot read these colors."
                return
            var current = self.a.replica.color(LEFT_WING)
            var right: Optional[Int] = None
            if paired:
                right = self.a.replica.color(RIGHT_WING)
            var rgb = _suggest(current, right)
            if self.a.propose(LEFT_WING, rgb, paired=paired, replacing=shown_request) == NO_REQUEST:
                self.status = "Suggestions are unavailable."
                return
            self.status = "Preview the swatch in A."
        elif action == DISCARD:
            if self.a.reject(shown_request):
                self.status = "Dismissed without changing the art."
        elif action == CONFIRM:
            if shown_request == NO_REQUEST or shown_request != self.a.pending:
                return
            # Two events can refer to the same published frame. Preserve
            # the stale suggestion for Refresh if an edit landed first.
            if self.a.stale():
                self.preview = False
                self.status = "The colors changed. Refresh to review again."
                return
            var result = self.a.accept(shown_request, True)
            if result == STALE:
                self.status = "The colors changed. Ask for a new suggestion."
            elif result == APPLIED:
                self.status = "Applied the color. Undo in A to revert."
            else:
                self.status = "Accept is unavailable. The suggestion is still open."
                return
        elif action == A_UNDO or action == B_UNDO:
            var changed = self.a.undo() if action == A_UNDO else self.b.undo()
            self.status = "Undid one local edit." if changed else "No local edit to undo."
        elif action == A_LEFT or action == A_RIGHT:
            _paint(self.a, LEFT_WING if action == A_LEFT else RIGHT_WING, TEAL)
            self.status = "A painted a wing. Repeat for gold."
        elif action == B_LEFT or action == B_RIGHT:
            _paint(self.b, LEFT_WING if action == B_LEFT else RIGHT_WING, IRIS)
            self.status = "B painted a wing. Repeat for gold."
        else:
            return
        if self.connected:
            var left_b = self.b.replica.color(LEFT_WING)
            var right_b = self.b.replica.color(RIGHT_WING)
            if action == LINK:
                self.left.observe(self.a, self.b, LEFT_WING)
                self.right.observe(self.a, self.b, RIGHT_WING)
            var start = perf_counter_ns()
            exchange(self.a, self.b)
            self.exchange_ns = Int(perf_counter_ns() - start)
            self.left.finish(self.a, LEFT_WING, left_b)
            self.right.finish(self.a, RIGHT_WING, right_b)
            if self.choosing():
                if action == LINK:
                    self.status = "Both artists edited the same wing."
                elif action == RESTORE_LEFT:
                    self.status = "Restored the left wing."
                elif action == RESTORE_RIGHT:
                    self.status = "Restored the right wing."
        if not self.a.pending or self.a.stale():
            self.preview = False
