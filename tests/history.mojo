"""Typed snapshot history parity with the public Python history behavior."""

from std.collections import List
from std.memory import ArcPointer
from moxi.history import History, HistoryMode


@fieldwise_init
struct Counter(Equatable, ImplicitlyCopyable):
    var count: Int


def check(value: Bool, message: String) raises:
    if not value:
        raise Error(message)


def set_count(mut model: Counter, mut history: History[Counter], count: Int, label: String) raises:
    history.begin(model, label)
    model.count = count
    check(history.commit(model), "changed counter records an edit")


def first_edit_uses_live_model() raises:
    var model = Counter(0)
    var history = History[Counter]()
    # A session can restore the model after constructing its history.
    model.count = 12
    check(not history.can_undo(model) and not history.can_redo(model), "empty history navigation")
    check(len(history.redo_branches(model)) == 0, "empty history branches")
    check(not history.undo(model) and not history.redo(model), "empty history operations")
    history.begin(model, "No change")
    check(not history.commit(model), "initial no-op records nothing")
    model.count = 20
    set_count(model, history, 21, "Increment")
    check(history.undo(model) and model.count == 20, "first edit captures live state")
    check(not history.can_undo(model), "first edit has one parent")
    check(history.can_redo(model) and history.redo_branches(model) == List[String](["Increment"]), "first redo label")
    check(history.redo(model) and model.count == 21, "first redo restores edit")


def linear_no_op_and_replacement() raises:
    var model = Counter(0)
    var history = History[Counter]()
    set_count(model, history, 1, "First")
    set_count(model, history, 2, "Second")
    check(history.undo(model) and model.count == 1, "linear undo")
    history.begin(model, "No change")
    model.count = 3
    check(model.count == 3, "grouped edit can expose an intermediate value")
    model.count = 1
    check(not history.commit(model), "multi-step no-op records nothing")
    check(history.redo_branches(model) == List[String](["Second"]), "no-op preserves redo")
    set_count(model, history, 4, "Replacement")
    check(not history.redo(model), "linear replacement discards redo")
    check(history.undo(model) and model.count == 1, "undo replacement")
    check(history.redo_branches(model) == List[String](["Replacement"]), "replacement label")
    check(history.undo(model) and model.count == 0, "replacement preserves ancestors")
    check(history.redo(model) and model.count == 1, "redo ancestor")
    check(history.redo(model) and model.count == 4, "redo replacement")


def retained_edit_counts() raises:
    var modes = List[HistoryMode]([HistoryMode.SINGLE, HistoryMode.LINEAR, HistoryMode.LINEAR])
    var oldest = List[Int]([3, 2, 0])
    for index in range(len(modes)):
        var model = Counter(0)
        var history = History[Counter](mode=modes[index])
        if index == 1:
            history = History[Counter](mode=HistoryMode.LINEAR, limit=2)
        for count in range(1, 5):
            set_count(model, history, count, String(count))
        for count in range(3, oldest[index] - 1, -1):
            check(history.undo(model) and model.count == count, "retained undo count")
        check(not history.undo(model), "undo stops at retained root")
        for count in range(oldest[index] + 1, 5):
            check(history.redo(model) and model.count == count, "retained redo count")
        check(not history.redo(model), "redo stops at newest state")

    # Pruning must preserve valid links after undo and replacement edits too.
    var model = Counter(0)
    var history = History[Counter](limit=2)
    for count in range(1, 5):
        set_count(model, history, count, String(count))
    check(history.undo(model), "bounded history undo before replacement")
    set_count(model, history, 8, "Replace")
    set_count(model, history, 9, "Prune again")
    check(history.undo(model) and model.count == 8, "bounded replacement undo")
    check(history.undo(model) and model.count == 3, "bounded replacement root")
    check(not history.undo(model), "bounded replacement drops old roots")
    check(history.redo(model) and model.count == 8, "bounded replacement redo")
    check(history.redo(model) and model.count == 9, "bounded latest redo")


def invalid_configuration() raises:
    for limit in [0, -1]:
        var rejected = False
        try:
            var history = History[Counter](limit=limit)
        except:
            rejected = True
        check(rejected, "linear limit must be positive")
    for mode in [HistoryMode.SINGLE, HistoryMode.TREE]:
        var rejected = False
        try:
            var history = History[Counter](mode=mode, limit=2)
        except:
            rejected = True
        check(rejected, "limits apply only to linear mode")
    var rejected = False
    try:
        var history = History[Counter](mode=HistoryMode(99))
    except:
        rejected = True
    check(rejected, "invalid history mode rejected")


def tree_branch_selection() raises:
    var model = Counter(0)
    var history = History[Counter](mode=HistoryMode.TREE)
    set_count(model, history, 1, "First")
    set_count(model, history, 2, "Nested")
    check(history.undo(model) and history.undo(model) and model.count == 0, "tree returns to fork")
    set_count(model, history, 3, "Second")
    check(history.undo(model) and model.count == 0, "tree second branch undo")
    check(history.redo_branches(model) == List[String](["First", "Second"]), "tree labels in creation order")
    check(not history.redo(model, -1) and not history.redo(model, 2), "invalid branch indexes rejected")
    check(history.redo(model) and model.count == 3, "tree prefers most recent branch")
    check(history.undo(model), "tree returns from preferred branch")
    check(history.redo(model, 0) and model.count == 1, "tree selects older branch")
    check(history.redo_branches(model) == List[String](["Nested"]), "tree exposes immediate children only")
    check(history.redo(model) and model.count == 2, "tree retains nested branch")
    check(history.undo(model) and history.undo(model), "tree navigates back from nested branch")
    check(history.redo(model) and model.count == 1, "tree remembers visited branch")
    check(history.undo(model), "tree undo before duplicate label")
    set_count(model, history, 4, "First")
    check(history.undo(model), "duplicate-label branch undo")
    check(history.redo_branches(model) == List[String](["First", "Second", "First"]), "branch labels need not be unique")
    check(history.redo(model, 2) and model.count == 4, "branch identity uses index")


def deep_tree_path() raises:
    var model = Counter(0)
    var history = History[Counter](mode=HistoryMode.TREE)
    for count in range(1, 1501):
        set_count(model, history, count, String(count))
    for count in range(1499, -1, -1):
        check(history.undo(model) and model.count == count, "deep tree uses flat local snapshots")
    check(not history.can_undo(model), "deep tree reaches root")
    check(history.redo(model) and model.count == 1, "deep tree redo")


struct Item(Equatable, ImplicitlyCopyable):
    var tags: List[String]

    def __init__(out self):
        self.tags = List[String]()

    def __init__(out self, *, copy: Self):
        self.tags = copy.tags.copy()


struct Collection(Equatable, ImplicitlyCopyable):
    var name: String
    var items: List[Item]

    def __init__(out self):
        self.name = "Original"
        self.items = List[Item]([Item()])

    def __init__(out self, *, copy: Self):
        self.name = copy.name
        self.items = copy.items.copy()


def nested_values_are_detached() raises:
    var model = Collection()
    var history = History[Collection]()
    history.begin(model, "Tag item")
    model.name = "Tagged"
    model.items[0].tags.append("active")
    check(history.commit(model), "nested value edit")
    check(history.undo(model), "nested value undo")
    check(model.name == "Original" and len(model.items[0].tags) == 0, "nested snapshots keep model types and values")
    var separate = model
    separate.items[0].tags.append("outside")
    check(history.redo(model), "nested redo after independent mutation")
    check(model.name == "Tagged" and model.items[0].tags == List[String](["active"]), "snapshots detached from live nested values")
    check(history.undo(model), "nested second undo")
    check(len(model.items[0].tags) == 0, "restored model does not mutate root snapshot")


def cancel_and_edit_protocol() raises:
    var model = Counter(0)
    var history = History[Counter]()
    set_count(model, history, 1, "Increment")
    check(history.undo(model), "undo before canceled edit")
    history.begin(model, "Cancel")
    model.count = 2
    check(history.is_editing(), "active transaction query")
    check(not history.can_redo(model) and not history.redo(model), "active edit disables redo")
    check(not history.can_undo(model) and not history.undo(model), "active edit disables undo")
    check(len(history.redo_branches(model)) == 0, "active edit hides branches")
    var rejected = False
    try:
        history.begin(model, "Nested")
    except:
        rejected = True
    check(rejected and model.count == 2, "nested begin fails without altering model")
    history.cancel(model)
    check(model.count == 0 and not history.is_editing(), "cancel restores before state")
    # A caller can roll back a failed multi-step operation explicitly.
    try:
        history.begin(model, "Abort")
        model.count = 3
        raise Error("abort")
    except:
        history.cancel(model)
    check(model.count == 0, "exception handler rolls back grouped edit")
    check(history.redo_branches(model) == List[String](["Increment"]), "cancel preserves redo")
    check(history.redo(model) and model.count == 1, "redo after cancellation")
    rejected = False
    try:
        _ = history.commit(model)
    except:
        rejected = True
    check(rejected, "commit requires active edit")
    rejected = False
    try:
        history.cancel(model)
    except:
        rejected = True
    check(rejected, "cancel requires active edit")


def external_changes_rebase() raises:
    for mode in [HistoryMode.SINGLE, HistoryMode.LINEAR, HistoryMode.TREE]:
        var model = Counter(0)
        var history = History[Counter](mode=mode)
        set_count(model, history, 1, "First")
        check(history.undo(model), "undo before external mutation")
        model.count = 9
        check(len(history.redo_branches(model)) == 0, "external mutation hides stale branches")
        check(not history.redo(model) and model.count == 9, "external mutation blocks stale redo")
        set_count(model, history, 10, "After external change")
        model.count = 11
        check(not history.undo(model) and model.count == 11, "external mutation blocks stale undo")
        set_count(model, history, 12, "After another external change")
        check(history.undo(model) and model.count == 11, "next edit captures external state")
        check(not history.undo(model), "rebase discards stale ancestors")
        check(history.redo_branches(model) == List[String](["After another external change"]), "rebase exposes new branch only")
        model.count = 50
        history.begin(model, "External no-op")
        check(not history.commit(model), "external no-op rebases without an edit")
        check(not history.can_undo(model) and not history.can_redo(model), "external no-op discards stale history")
        set_count(model, history, 51, "New root")
        check(history.undo(model) and model.count == 50, "next root follows external no-op")


def increment(mut model: Counter):
    model.count += 1


def change_then_abort(mut model: Counter) raises:
    model.count = 99
    raise Error("abort discrete edit")


def leave_unchanged(mut model: Counter) raises:
    pass


def discrete_edits_are_exception_safe() raises:
    var model = Counter(0)
    var history = History[Counter]()
    check(history.edit(model, "Increment", increment) and model.count == 1, "discrete edit commits")
    check(history.undo(model), "undo before failed discrete edit")
    var rejected = False
    try:
        _ = history.edit(model, "Abort", change_then_abort)
    except:
        rejected = True
    check(rejected and model.count == 0 and not history.is_editing(), "discrete exception restores model and closes edit")
    check(history.redo_branches(model) == List[String](["Increment"]), "discrete exception preserves redo")
    check(not history.edit(model, "No change", leave_unchanged), "discrete no-op is not recorded")
    check(history.redo(model) and model.count == 1, "discrete no-op preserves redo")
    history.begin(model, "Gesture")
    rejected = False
    try:
        _ = history.edit(model, "Nested", increment)
    except:
        rejected = True
    check(rejected and history.is_editing() and model.count == 1, "discrete nested edit preserves existing transaction")
    history.cancel(model)


struct CopyStats:
    var copies: Int
    var live: Int

    def __init__(out self):
        self.copies = 0
        self.live = 0


struct CountedModel(Equatable, ImplicitlyCopyable):
    """Only count is model data; the shared counter instruments its lifetime."""

    var count: Int
    var stats: ArcPointer[CopyStats]

    def __init__(out self, count: Int, stats: ArcPointer[CopyStats]):
        self.count = count
        self.stats = stats
        self.stats[].live += 1

    def __init__(out self, *, copy: Self):
        self.count = copy.count
        self.stats = copy.stats
        self.stats[].copies += 1
        self.stats[].live += 1

    def __deinit__(deinit self):
        self.stats[].live -= 1

    def __eq__(self, other: Self) -> Bool:
        return self.count == other.count

    def __ne__(self, other: Self) -> Bool:
        return self.count != other.count


def exercise_single_copy_counts(stats: ArcPointer[CopyStats]) raises:
    var model = CountedModel(0, stats)
    var history = History[CountedModel](mode=HistoryMode.SINGLE)
    history.begin(model, "First")
    model.count = 1
    check(history.commit(model), "counted initial edit")
    check(stats[].live == 3, "single history retains only root and current snapshot")
    var copies = stats[].copies
    history.begin(model, "No change")
    check(stats[].copies == copies, "begin reuses cursor snapshot without a model copy")
    check(not history.commit(model) and stats[].copies == copies, "no-op does not copy recorded model")
    for count in range(2, 20):
        copies = stats[].copies
        history.begin(model, "Next")
        check(stats[].copies == copies, "single begin avoids repeated large-model copy")
        model.count = count
        check(history.commit(model), "counted next edit")
        check(stats[].copies == copies + 1, "single commit copies only new model snapshot")
        check(stats[].live == 3, "single pruning releases old snapshots")
    model.count = 90
    history.begin(model, "External")
    check(stats[].live == 2, "rebase releases stale snapshots")
    history.cancel(model)
    check(stats[].live == 1, "cancel releases captured before state")
    check(model.count == 90, "canceled external edit restores its live model")


def single_reuses_and_releases_snapshots() raises:
    var stats = ArcPointer(CopyStats())
    exercise_single_copy_counts(stats)
    check(stats[].live == 0, "history does not retain the live model after scope exit")


def copied_history_is_independent() raises:
    var model = Collection()
    var history = History[Collection](mode=HistoryMode.TREE)
    history.begin(model, "Tag")
    model.items[0].tags.append("active")
    check(history.commit(model), "copy fixture edit")
    var other_history = history
    var other_model = model
    check(other_history.undo(other_model), "copied history navigates independently")
    check(not history.can_redo(model), "copy navigation preserves original cursor")
    other_history.begin(other_model, "Other")
    other_model.items[0].tags.append("other")
    check(other_history.commit(other_model), "copy creates independent branch")
    check(history.undo(model), "original history still navigates")
    check(history.redo_branches(model) == List[String](["Tag"]), "copy branch does not affect original graph")
    check(history.redo(model) and model.items[0].tags == List[String](["active"]), "copy snapshots are independent")
    history.begin(model, "Pending")
    model.name = "Changed"
    var pending_copy = history
    var pending_model = model
    pending_copy.cancel(pending_model)
    check(pending_model.name == "Original" and history.is_editing(), "active history copies own their transaction")
    history.cancel(model)


def main() raises:
    first_edit_uses_live_model()
    linear_no_op_and_replacement()
    retained_edit_counts()
    invalid_configuration()
    tree_branch_selection()
    deep_tree_path()
    nested_values_are_detached()
    cancel_and_edit_protocol()
    external_changes_rebase()
    discrete_edits_are_exception_safe()
    single_reuses_and_releases_snapshots()
    copied_history_is_independent()
    print("history: single, bounded/full linear, tree branches, transactions, no-ops, detached typed values and rebasing PASS")
