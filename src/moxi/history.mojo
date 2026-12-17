"""Typed snapshot undo/redo with explicit, grouped model transactions.

Models must compare by value and copy their mutable values into independent
storage. Ordinary value fields and value-semantic collections satisfy this
contract; models containing shared references must provide a detached copy.
History stores model snapshots, never a reference to the live component.
"""

from std.collections import List, Optional


@fieldwise_init
struct HistoryMode(Equatable, ImplicitlyCopyable):
    """Single edit, bounded/unbounded linear history, or an unbounded tree."""

    var value: Int

    comptime SINGLE = Self(0)
    comptime LINEAR = Self(1)
    comptime TREE = Self(2)


comptime _NO_REVISION = -1
comptime _UNLIMITED = 0

# Negative ids outside the ordinary application and accessibility ranges.
comptime HISTORY_UNDO_ACTION = -1001
comptime HISTORY_REDO_ACTION = -1002


trait HistoryConfiguration:
    comptime State: ImplicitlyCopyable & Equatable & Deinitable
    comptime mode: HistoryMode
    comptime limit: Int
    comptime enabled: Bool


struct HistoryOptions[
    Model: ImplicitlyCopyable & Equatable & Deinitable,
    Mode: HistoryMode = HistoryMode.LINEAR,
    Limit: Int = _UNLIMITED,
    Enabled: Bool = True,
](HistoryConfiguration):
    """Opt in to automatic App history for the component's typed model."""

    comptime State = Self.Model
    comptime mode = Self.Mode
    comptime limit = Self.Limit
    comptime enabled = Self.Enabled


@fieldwise_init
struct _HistorySettings(ImplicitlyCopyable):
    var mode: HistoryMode
    var limit: Int


struct _Revision[Model: ImplicitlyCopyable & Equatable & Deinitable](ImplicitlyCopyable):
    var state: Self.Model
    var label: String
    var parent: Int
    var children: List[Int]
    var preferred_child: Int

    def __init__(out self, state: Self.Model, label: String = "", parent: Int = _NO_REVISION):
        self.state = state
        self.label = label
        self.parent = parent
        self.children = List[Int]()
        self.preferred_child = _NO_REVISION

    def __init__(out self, *, copy: Self):
        self.state = copy.state
        self.label = copy.label
        self.parent = copy.parent
        self.children = copy.children.copy()
        self.preferred_child = copy.preferred_child


struct History[Model: ImplicitlyCopyable & Equatable & Deinitable](ImplicitlyCopyable):
    """Record complete typed model values using begin/commit/cancel.

    The first begin captures the live model, including any session restoration
    performed after construction. An external model change disables navigation
    until begin starts a fresh history. A linear limit counts retained edits;
    single mode retains one edit, and tree mode retains every branch.

    Keep history outside Model. Begin an edit before changing the model, then
    commit once to group any number of changes, or cancel to restore the model.
    Navigation returns False while an edit is active or the live model differs
    from its recorded snapshot. Commit returns whether an edit was recorded.
    """

    var _mode: HistoryMode
    var _limit: Int
    var _revisions: List[_Revision[Self.Model]]
    var _cursor: Int
    var _before: Optional[Self.Model]
    var _before_revision: Int
    var _label: String

    def __init__(
        out self,
        *,
        mode: HistoryMode = HistoryMode.LINEAR,
        limit: Optional[Int] = None,
    ) raises:
        if mode != HistoryMode.SINGLE and mode != HistoryMode.LINEAR and mode != HistoryMode.TREE:
            raise Error("mode must be a HistoryMode")
        if limit and (mode != HistoryMode.LINEAR or limit.value() < 1):
            raise Error("limit must be a positive integer for linear history")
        self = Self(_HistorySettings(mode, limit.value() if limit else _UNLIMITED))

    def __init__(out self, settings: _HistorySettings):
        self._mode = settings.mode
        self._limit = 1 if settings.mode == HistoryMode.SINGLE else settings.limit
        self._revisions = List[_Revision[Self.Model]]()
        self._cursor = _NO_REVISION
        self._before = Optional[Self.Model]()
        self._before_revision = _NO_REVISION
        self._label = ""

    def __init__(out self, *, copy: Self):
        self._mode = copy._mode
        self._limit = copy._limit
        self._revisions = copy._revisions.copy()
        self._cursor = copy._cursor
        self._before = copy._before
        self._before_revision = copy._before_revision
        self._label = copy._label

    def is_editing(self) -> Bool:
        return Bool(self._before) or self._before_revision != _NO_REVISION

    def begin(mut self, model: Self.Model, label: String) raises:
        """Capture the live model before a possibly multi-step edit."""
        if self.is_editing():
            raise Error("A history edit is already active")
        self._begin(model, label)

    def _begin(mut self, model: Self.Model, label: String):
        if self._cursor != _NO_REVISION and model == self._revisions[self._cursor].state:
            # The cursor already owns an independent copy of these values.
            self._before_revision = self._cursor
        else:
            if self._cursor != _NO_REVISION:
                self._revisions.clear()
                self._cursor = _NO_REVISION
            self._before = Optional(model)
        self._label = label

    def commit(mut self, model: Self.Model) raises -> Bool:
        """Record a changed model, preserving existing redo for a no-op."""
        if not self.is_editing():
            raise Error("No history edit is active")
        return self._commit(model)

    def _commit(mut self, model: Self.Model) -> Bool:
        var unchanged: Bool
        if self._before_revision != _NO_REVISION:
            unchanged = model == self._revisions[self._before_revision].state
        else:
            unchanged = model == self._before.value()
        if unchanged:
            self._finish_edit()
            return False
        if self._cursor == _NO_REVISION:
            self._revisions.append(_Revision[Self.Model](self._before.value()))
            self._cursor = 0

        # Linear redo is a suffix. Removing it also releases its snapshots.
        if self._mode != HistoryMode.TREE:
            while len(self._revisions) > self._cursor + 1:
                _ = self._revisions.pop()
            self._revisions[self._cursor].children.clear()

        var child = len(self._revisions)
        self._revisions.append(_Revision[Self.Model](model, self._label, self._cursor))
        self._revisions[self._cursor].children.append(child)
        self._revisions[self._cursor].preferred_child = child
        self._cursor = child
        if self._limit != _UNLIMITED and len(self._revisions) > self._limit + 1:
            self._prune_oldest()
        self._finish_edit()
        return True

    def cancel(mut self, mut model: Self.Model) raises:
        """Restore the model captured at begin and discard the edit."""
        if not self.is_editing():
            raise Error("No history edit is active")
        if self._before_revision != _NO_REVISION:
            model = self._revisions[self._before_revision].state
        else:
            model = self._before.value()
        self._finish_edit()

    def edit(
        mut self,
        mut model: Self.Model,
        label: String,
        operation: def(mut Self.Model) raises thin -> None,
    ) raises -> Bool:
        """Run a discrete edit, rolling back and rethrowing on an exception."""
        self.begin(model, label)
        try:
            operation(model)
            return self.commit(model)
        except error:
            self.cancel(model)
            raise error

    def can_undo(self, model: Self.Model) -> Bool:
        return not self.is_editing() and self._can_undo_snapshot(model)

    def can_redo(self, model: Self.Model) -> Bool:
        return not self.is_editing() and self._can_redo_snapshot(model)

    def redo_branches(self, model: Self.Model) -> List[String]:
        """Immediate child labels in creation order, when redo is available."""
        if self.is_editing():
            return List[String]()
        return self._redo_snapshot_branches(model)

    def _can_undo_snapshot(self, model: Self.Model) -> Bool:
        return self._matches_snapshot(model) and self._revisions[self._cursor].parent != _NO_REVISION

    def _can_redo_snapshot(self, model: Self.Model) -> Bool:
        return self._matches_snapshot(model) and self._revisions[self._cursor].preferred_child != _NO_REVISION

    def _redo_snapshot_branches(self, model: Self.Model) -> List[String]:
        var labels = List[String]()
        if self._can_redo_snapshot(model):
            for child in self._revisions[self._cursor].children:
                labels.append(self._revisions[child].label)
        return labels^

    def undo(mut self, mut model: Self.Model) -> Bool:
        if not self.can_undo(model):
            return False
        var parent = self._revisions[self._cursor].parent
        model = self._revisions[parent].state
        self._revisions[parent].preferred_child = self._cursor
        self._cursor = parent
        return True

    def redo(mut self, mut model: Self.Model) -> Bool:
        """Visit the last-used immediate child."""
        if not self.can_redo(model):
            return False
        return self._restore_child(model, self._revisions[self._cursor].preferred_child)

    def redo(mut self, mut model: Self.Model, branch: Int) -> Bool:
        """Visit an immediate child by its zero-based creation-order index."""
        if not self.can_redo(model):
            return False
        if branch < 0 or branch >= len(self._revisions[self._cursor].children):
            return False
        return self._restore_child(model, self._revisions[self._cursor].children[branch])

    def _matches_snapshot(self, model: Self.Model) -> Bool:
        return self._cursor != _NO_REVISION and model == self._revisions[self._cursor].state

    def _restore_child(mut self, mut model: Self.Model, child: Int) -> Bool:
        model = self._revisions[child].state
        self._cursor = child
        return True

    def _finish_edit(mut self):
        self._before = Optional[Self.Model]()
        self._before_revision = _NO_REVISION
        self._label = ""

    def _prune_oldest(mut self):
        # Only linear histories are bounded; the remaining graph is one path.
        _ = self._revisions.pop(0)
        self._cursor -= 1
        for index in range(len(self._revisions)):
            if self._revisions[index].parent != _NO_REVISION:
                self._revisions[index].parent -= 1
            if self._revisions[index].preferred_child != _NO_REVISION:
                self._revisions[index].preferred_child -= 1
            for branch in range(len(self._revisions[index].children)):
                self._revisions[index].children[branch] -= 1
        self._revisions[0].parent = _NO_REVISION
        self._revisions[0].label = ""
