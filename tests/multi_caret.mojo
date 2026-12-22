"""Local editor transactions, bookmarks and delayed text delivery."""

from moxi.controls_text import TextInputState
from moxi.multi_caret import (
    MultiCaretEditor,
    TextAffinity,
    TextEditTarget,
    TextSelection,
)
from moxi.text_boundary import next_text_boundary


comptime TARGET = TextEditTarget(1, 2, 3, 4)


def check(value: Bool, message: String) raises:
    if not value:
        raise Error(message)


def transactions() raises:
    var editor = MultiCaretEditor(TARGET, "abcd")
    var primary = TextSelection(2, 2, TextAffinity.UPSTREAM)
    editor.select(primary)
    editor.add_selection(TextSelection(4, 4))
    editor.add_selection(TextSelection(0, 0))
    editor.add_selection(TextSelection(2, 2))
    check(editor.count() == 3 and editor.primary() == primary, "deduplicate, keep affinity")
    check(editor.insert_text("XY"), "paste")
    check(editor.text() == "XYabXYcdXY", "all ranges read the original")
    check(editor.cursor() == 6 and editor.anchor() == -1, "primary offset")
    check(editor.selection(0).cursor == 2 and editor.selection(2).cursor == 10, "offsets")
    editor.keep_primary()
    check(editor.count() == 1 and editor.cursor() == 6, "escape")
    check(editor.undo() and not editor.undo(), "one undo for three carets")
    check(editor.text() == "abcd" and editor.primary() == primary, "undo bookmark")
    check(editor.count() == 3, "selection-only change did not break undo")
    check(not editor.insert_text("") and editor.redo(), "empty input preserves redo")
    check(editor.count() == 3 and editor.cursor() == 6, "redo bookmark")
    editor.select(TextSelection(4, 2))
    check(editor.insert_text("!"), "second transaction")
    check(editor.undo() and editor.primary() == TextSelection(4, 2), "second bookmark")
    check(editor.undo() and editor.primary() == primary, "prior bookmark independent")
    check(editor.redo() and editor.redo() and editor.text() == "XY!XYcdXY", "redo both")
    check(editor.undo() and editor.insert_text("?") and not editor.redo(), "new branch")


def selection_changes() raises:
    var editor = MultiCaretEditor(TARGET, "aaa", history_limit=1)
    editor.select(TextSelection(1, 2))
    editor.add_selection(TextSelection(0, 1))
    editor.add_selection(TextSelection(2, 3))
    check(editor.primary_index() == 1, "sorted primary")
    var capture = editor.capture()
    check(editor.commit_text(capture, "a"), "retyping collapses equal selections")
    check(editor.anchor() == -1 and editor.cursor() == 2 and not editor.undo(), "no entry")
    check(not editor.commit_text(capture, "a"), "consume identical commit once")
    check(editor.remove_selection(0) and editor.primary_index() == 0, "shift primary")
    check(editor.remove_selection(0) and editor.cursor() == 3, "promote neighbor")
    check(not editor.remove_selection(0), "must retain one caret")
    check(editor.insert_text("b") and editor.insert_text("c"), "bounded history edits")
    check(editor.undo() and not editor.undo() and editor.text() == "aaab", "bounded retention")
    check(editor.replace_text_range(editor.capture(), "", 0, 4), "addressed full deletion")
    check(editor.text() == "" and editor.cursor() == 0, "empty document")


def intersections() raises:
    var editor = MultiCaretEditor(TARGET, "0123456789")
    editor.select(TextSelection(7, 5, TextAffinity.UPSTREAM))
    editor.add_selection(TextSelection(1, 3))
    editor.add_selection(TextSelection(8, 10))
    editor.add_selection(TextSelection(2, 8))
    editor.add_selection(TextSelection(1, 1))
    editor.add_selection(TextSelection(6, 6))
    var merged = TextSelection(8, 1, TextAffinity.UPSTREAM)
    check(editor.count() == 2 and editor.primary() == merged, "bridge and preserve direction")
    check(editor.insert_text("🙂") and editor.text() == "0🙂🙂", "adjacent spans stay distinct")
    check(editor.undo() and editor.primary() == merged, "undo restores normalized ranges")
    check(editor.delete_backward() and editor.text() == "0", "delete adjacent spans")
    check(editor.count() == 1 and editor.cursor() == 1, "coincident results merge")
    check(editor.primary().affinity == TextAffinity.UPSTREAM, "merged primary survives")
    editor.select(TextSelection(0, 0))
    editor.add_selection(TextSelection(1, 1), primary=True)
    check(editor.delete_forward() and editor.text() == "", "end caret cannot erase twice")
    check(not editor.delete_forward() and not editor.delete_backward(), "empty no-op")
    check(editor.undo() and editor.cursor() == 1 and editor.count() == 2, "no phantom edit")


def unicode_edits() raises:
    var original = "é|👩🏽‍💻|שָ|🇺🇸"
    var editor = MultiCaretEditor(TARGET, original)
    editor.select(TextSelection(1, 1))
    check(editor.cursor() == 0, "snap inside decomposed accent")
    editor.add_selection(TextSelection(3, 3))
    editor.add_selection(TextSelection(8, 8))
    editor.add_selection(TextSelection(11, 11))
    editor.move_right(extend=True)
    check(editor.selection(1) == TextSelection(3, 7), "extend across ZWJ emoji")
    check(editor.selection(2) == TextSelection(8, 10), "logical RTL extent")
    editor.move_right()
    check(editor.delete_backward() and editor.text() == "|||", "whole clusters backward")
    check(editor.undo() and editor.text() == original, "restore original scalars")
    editor.move_left()
    check(editor.delete_forward() and editor.text() == "|||", "whole clusters forward")
    var join = MultiCaretEditor(TARGET, "🇺x🇸")
    join.select(TextSelection(1, 2))
    check(join.delete_backward() and join.text() == "🇺🇸", "new cluster across splice")
    check(join.cursor() == 0, "caret revalidated after join")


def captures() raises:
    var editor = MultiCaretEditor(TARGET, "🙂á|b")
    editor.add_selection(TextSelection(0, 0))
    var capture = editor.capture()
    for other in [
        TextEditTarget(9, 2, 3, 4),
        TextEditTarget(1, 9, 3, 4),
        TextEditTarget(1, 2, 9, 4),
        TextEditTarget(1, 2, 3, 9),
    ]:
        var foreign = MultiCaretEditor(other, editor.text())
        foreign.add_selection(TextSelection(0, 0))
        check(not foreign.commit_text(capture, "!"), "foreign plain commit")
        check(not foreign.replace_text_range(capture, "", 2, 3), "foreign native edit")
        check(foreign.text() == editor.text() and not foreign.undo(), "isolated history")
    check(not editor.replace_text_range(capture, "x", -1, 0), "negative offset")
    check(not editor.replace_text_range(capture, "x", 2, 1), "reversed offset")
    check(not editor.replace_text_range(capture, "x", 0, 6), "out of bounds")
    check(editor.replace_text_range(capture, "", 2, 3), "native delete only the mark")
    check(editor.text() == "🙂a|b" and editor.count() == 1 and editor.cursor() == 2, "once")
    check(editor.undo() and editor.count() == 2, "native undo restores secondary")
    check(not editor.commit_text(capture, "!"), "undo cannot resurrect capture")
    capture = editor.capture()
    editor.cancel_capture()
    check(not editor.commit_text(capture, "!"), "cancel")
    capture = editor.capture()
    editor.move_left()
    check(not editor.replace_text_range(capture, "", 2, 3), "selection changed")
    capture = editor.capture()
    check(editor.commit_text(capture, "候") and editor.text() == "候🙂á|候b", "mirror commit")
    check(not editor.commit_text(capture, "候"), "replay rejected")
    check(editor.undo() and not editor.undo(), "failed edits leave no history")


def compare_disjoint_insertions() raises:
    # Differential oracle: right-to-left single-caret edits keep source offsets valid.
    var source = "á🙂אב\r\nx"
    var left = 0
    var length = source.count_codepoints()
    while left < length:
        var right = next_text_boundary(source, left)
        while right <= length:
            var single = TextInputState(source)
            single.cursor = right
            check(single.insert_text("✎!"), "reference right")
            single.cursor = left
            check(single.insert_text("✎!"), "reference left")
            var editor = MultiCaretEditor(TARGET, source)
            editor.select(TextSelection(right, right))
            editor.add_selection(TextSelection(left, left))
            check(editor.insert_text("✎!") and editor.text() == single.text, "reference parity")
            check(editor.cursor() == right + 4 and editor.selection(0).cursor == left + 2, "shift")
            if right == length:
                break
            right = next_text_boundary(source, right)
        left = next_text_boundary(source, left)


def main() raises:
    transactions()
    selection_changes()
    intersections()
    unicode_edits()
    captures()
    compare_disjoint_insertions()
    print("multi-caret transactions, Unicode, scoped captures and single-caret parity PASS")
