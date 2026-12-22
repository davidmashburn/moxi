"""Opt-in local, single-writer text editing. Offsets count Unicode codepoints.

One editor owns one document for one participant/view lifetime. Create a new
editor with a fresh target on rebind. Captures guard delayed input, not shared
document authorization. Marked text, clipboard and layout stay with the caller.
"""

from std.collections import List, Optional
from .history import History
from .text_boundary import clamp_text_boundary, next_text_boundary, previous_text_boundary


@fieldwise_init
struct TextEditTarget(Equatable, ImplicitlyCopyable):
    var document_id: Int
    var participant_id: Int
    var view_id: Int
    var lifetime: Int


@fieldwise_init
struct TextEditCapture(Equatable, ImplicitlyCopyable):
    var target: TextEditTarget
    var generation: Int


@fieldwise_init
struct TextAffinity(Equatable, ImplicitlyCopyable):
    var value: Int

    comptime UPSTREAM = Self(0)
    comptime DOWNSTREAM = Self(1)


struct TextSelection(Equatable, ImplicitlyCopyable):
    """The cursor is the moving end. Equal endpoints represent a caret."""

    var anchor: Int
    var cursor: Int
    var affinity: TextAffinity

    def __init__(
        out self, anchor: Int, cursor: Int, affinity: TextAffinity = TextAffinity.DOWNSTREAM
    ):
        self.anchor = anchor
        self.cursor = cursor
        self.affinity = affinity

    def start(self) -> Int:
        return min(self.anchor, self.cursor)

    def end(self) -> Int:
        return max(self.anchor, self.cursor)


struct _Selections(Equatable, ImplicitlyCopyable):
    var ranges: List[TextSelection]
    var primary: Int

    def __init__(out self):
        self.ranges = List[TextSelection]()
        self.primary = -1

    def __init__(out self, *, copy: Self):
        self.ranges = copy.ranges.copy()
        self.primary = copy.primary

    def add(mut self, selection: TextSelection, primary: Bool):
        """Merge intersections and carets on edges, but keep adjacent spans.

        The primary wins direction and affinity. Otherwise retain the first
        existing range's orientation when merging.
        """
        var lo = selection.start()
        var hi = selection.end()
        var owner = selection
        var owns_primary = primary
        var i = len(self.ranges)
        # Usually appending in document order, including after an edit.
        while i > 0:
            var old = self.ranges[i - 1]
            var both_spans = old.start() < old.end() and lo < hi
            if old.end() < lo or (old.end() == lo and both_spans):
                break
            i -= 1
            if old.start() > hi or (old.start() == hi and both_spans):
                continue
            if not owns_primary:
                owner = old
                owns_primary = i == self.primary
            lo = min(lo, old.start())
            hi = max(hi, old.end())
            _ = self.ranges.pop(i)
            if i < self.primary:
                self.primary -= 1
        if owns_primary:
            self.primary = i
        elif i <= self.primary:
            self.primary += 1
        if owner.cursor < owner.anchor:
            self.ranges.insert(i, TextSelection(hi, lo, owner.affinity))
        else:
            self.ranges.insert(i, TextSelection(lo, hi, owner.affinity))


@fieldwise_init
struct _Revision(Equatable, ImplicitlyCopyable):
    """Bookmarks belong to the edit. Moving a caret never rebases History."""

    var text: String
    var before: _Selections
    var after: _Selections


struct MultiCaretEditor(ImplicitlyCopyable):
    var _target: TextEditTarget
    var _generation: Int
    var _live: _Selections
    var _revision: _Revision
    var _history: History[_Revision]

    def __init__(
        out self, target: TextEditTarget, text: String, *, history_limit: Optional[Int] = None
    ) raises:
        self._target = target
        self._generation = 0
        self._live = _Selections()
        var end = text.count_codepoints()
        self._live.add(TextSelection(end, end), True)
        self._revision = _Revision(text, self._live, self._live)
        self._history = History[_Revision](limit=history_limit)

    def text(self) -> String:
        return self._revision.text

    def count(self) -> Int:
        return len(self._live.ranges)

    def selection(self, index: Int) -> TextSelection:
        return self._live.ranges[index]

    def primary_index(self) -> Int:
        return self._live.primary

    def primary(self) -> TextSelection:
        return self.selection(self._live.primary)

    def cursor(self) -> Int:
        return self.primary().cursor

    def anchor(self) -> Int:
        return -1 if self.primary().anchor == self.cursor() else self.primary().anchor

    def capture(self) -> TextEditCapture:
        """Capture when starting composition. Selection changes invalidate it."""
        return TextEditCapture(self._target, self._generation)

    def cancel_capture(mut self):
        """Invalidate pending delivery on composition cancellation or blur."""
        self._generation += 1

    def _clamped(self, selection: TextSelection) -> TextSelection:
        return TextSelection(
            clamp_text_boundary(self._revision.text, selection.anchor),
            clamp_text_boundary(self._revision.text, selection.cursor),
            selection.affinity,
        )

    def select(mut self, selection: TextSelection):
        self._live = _Selections()
        self.add_selection(selection, True)

    def add_selection(mut self, selection: TextSelection, primary: Bool = False):
        var bounded = self._clamped(selection)
        self._live.add(bounded, primary)
        self._generation += 1

    def remove_selection(mut self, index: Int) -> Bool:
        """Keep at least one range. Promote the next neighbor or the last."""
        if self.count() == 1 or index < 0 or index >= self.count():
            return False
        _ = self._live.ranges.pop(index)
        if index < self._live.primary or self._live.primary == self.count():
            self._live.primary -= 1
        self._generation += 1
        return True

    def keep_primary(mut self):
        var current = self.primary()
        self.select(current)

    def move_left(mut self, extend: Bool = False):
        self._move(backward=True, extend=extend)

    def move_right(mut self, extend: Bool = False):
        self._move(backward=False, extend=extend)

    def _move(mut self, *, backward: Bool, extend: Bool):
        """Logical grapheme movement. Visual bidi navigation needs layout."""
        var moved = _Selections()
        for i in range(self.count()):
            var span = self.selection(i)
            if not extend and span.anchor != span.cursor:
                span.cursor = span.start() if backward else span.end()
            elif backward:
                span.cursor = previous_text_boundary(self._revision.text, span.cursor)
            else:
                span.cursor = next_text_boundary(self._revision.text, span.cursor)
            if not extend:
                span.anchor = span.cursor
            moved.add(span, i == self._live.primary)
        # A boundary key that moved no caret must preserve a live IME capture.
        if moved != self._live:
            self._live = moved^
            self._generation += 1

    def move_selections(mut self, spans: List[TextSelection]) -> Bool:
        """Remap one destination per original range, then normalize together."""
        if len(spans) != self.count():
            return False
        var moved = _Selections()
        for i in range(self.count()):
            moved.add(self._clamped(spans[i]), i == self.primary_index())
        if moved == self._live:
            return False
        self._live = moved^
        self._generation += 1
        return True

    def add_next_occurrence(mut self) -> Bool:
        """Select the next matching, unoccupied span, wrapping once."""
        var span = self.primary()
        var text = self.text()
        var width = span.end() - span.start()
        if width == 0:
            var end = next_text_boundary(text, span.cursor)
            if end == span.cursor:
                return False
            self.add_selection(TextSelection(span.cursor, end), True)
            return True
        var needle = String(text[codepoint=span.start():span.end()])
        var length = text.count_codepoints()
        var pos = span.end()
        for _ in range(length):
            if pos >= length:
                pos = 0
            if pos == span.start():
                break
            var end = pos + width
            if (
                end <= length and text[codepoint=pos:end] == needle
                and clamp_text_boundary(text, end) == end
            ):
                var occupied = False
                for old in self._live.ranges:
                    if old.start() < end and old.end() > pos:
                        occupied = True
                        break
                if not occupied:
                    self.add_selection(TextSelection(pos, end), True)
                    return True
            pos = next_text_boundary(text, pos)
        return False

    def delete_selections(mut self) raises -> Bool:
        """Cut only nonempty spans. Preserve lone carets without deleting neighbors."""
        var targets = self._live
        return self._replace(targets, "")

    def insert_text(mut self, text: String) raises -> Bool:
        """Type or paste the same plain text at every normalized selection."""
        if not text:
            return False
        var targets = self._live
        return self._replace(targets, text)

    def commit_text(mut self, capture: TextEditCapture, text: String) raises -> Bool:
        return capture == self.capture() and self.insert_text(text)

    def replace_text_range(
        mut self, capture: TextEditCapture, text: String, start: Int, end: Int
    ) raises -> Bool:
        """Apply one addressed native edit and collapse to its resulting caret.

        Explicit codepoint bounds may address just a combining mark. Unlike
        local gestures they must not snap to a different source range.
        """
        if capture != self.capture() or start < 0 or start > end:
            return False
        if end > self._revision.text.count_codepoints():
            return False
        var targets = _Selections()
        targets.add(TextSelection(start, end), True)
        return self._replace(targets, text)

    def delete_backward(mut self) raises -> Bool:
        return self._delete(backward=True)

    def delete_forward(mut self) raises -> Bool:
        return self._delete(backward=False)

    def _delete(mut self, *, backward: Bool) raises -> Bool:
        var targets = _Selections()
        for i in range(self.count()):
            var span = self.selection(i)
            if span.anchor == span.cursor:
                if backward:
                    span.anchor = previous_text_boundary(self._revision.text, span.cursor)
                else:
                    span.anchor = next_text_boundary(self._revision.text, span.cursor)
            targets.add(span, i == self._live.primary)
        return self._replace(targets, "")

    def _replace(mut self, targets: _Selections, replacement: String) raises -> Bool:
        # Read every span against the same source. Accumulate output offsets
        # separately; earlier insertions must never move a later source range.
        var updated = String()
        var consumed = 0
        var written = 0
        var width = replacement.count_codepoints()
        var ends = List[Int]()
        for span in targets.ranges:
            var start = span.start()
            updated += self._revision.text[codepoint=consumed:start]
            updated += replacement
            written += start - consumed + width
            ends.append(written)
            consumed = span.end()
        updated += self._revision.text[codepoint=consumed:]
        if not replacement and updated == self._revision.text:
            return False

        # Joining fragments can form new graphemes or coincident carets.
        var after = _Selections()
        for i in range(len(ends)):
            var pos = clamp_text_boundary(updated, ends[i])
            after.add(TextSelection(pos, pos, targets.ranges[i].affinity), i == targets.primary)
        if updated == self._revision.text:
            # Retyping a selection consumes it without a document undo entry.
            self._live = after^
            self._generation += 1
            return True
        self._history.begin(self._revision, "Edit text")
        self._revision = _Revision(updated, self._live, after)
        self._live = after
        self._generation += 1
        return self._history.commit(self._revision)

    def undo(mut self) -> Bool:
        var before = self._revision.before
        if not self._history.undo(self._revision):
            return False
        self._live = before
        self._generation += 1
        return True

    def redo(mut self) -> Bool:
        if not self._history.redo(self._revision):
            return False
        self._live = self._revision.after
        self._generation += 1
        return True
