from moxi_math import MathEditorState, MathPosition, MathCommand, MathKind, ScriptSlot
from moxi_math.model import MAX_TOKEN_BYTES
from moxi_math.input import MathDeleteHold
from moxi.event import KEY_BACKSPACE, KEY_DELETE
from std.collections import List
from std.testing import assert_equal, assert_true

def check_directed_ranges() raises:
    var editor = MathEditorState("row(abcdef, frac(gh, ij), klmnop)")
    var children = editor.document.nodes[editor.document.root].children.copy()
    var first = MathPosition(editor.document.nodes[children[0]].id, 2)
    var last = MathPosition(editor.document.nodes[children[2]].id, 3)
    editor.set_caret(first)
    editor.set_caret(last, True)
    assert_true(editor.has_range_selection())
    assert_true(not editor.has_text_selection())
    assert_equal(editor.selected, -1)
    assert_equal(editor.copy_text(), "row(cdef, frac(gh, ij), klm)")
    assert_equal(len(editor.range_spans()), 3)
    editor.set_caret(first, True)
    assert_true(not editor.has_range_selection())
    editor.set_caret(last)
    editor.set_caret(first, True)
    assert_equal(editor.selection_anchor.id, last.id)
    assert_equal(editor.caret.id, first.id)
    assert_equal(editor.copy_fragment_text(), "row(cdef, frac(gh, ij), klm)")
    editor.delete()
    assert_equal(editor.document.text(), "row(ab, nop)")
    assert_equal(editor.caret.id, first.id)
    assert_equal(editor.caret.offset, 2)
    editor.command(MathCommand.UNDO)
    assert_equal(editor.copy_text(), "row(cdef, frac(gh, ij), klm)")
    assert_equal(editor.selection_anchor.id, last.id)
    editor.horizontal(1)
    assert_equal(editor.caret.id, last.id)
    assert_equal(editor.caret.offset, last.offset)
    assert_true(not editor.has_range_selection())

def check_fraction_ranges() raises:
    var editor = MathEditorState("frac(abcdef, ghijkl)")
    var children = editor.document.nodes[editor.document.root].children.copy()
    var first = MathPosition(editor.document.nodes[children[0]].id, 3)
    var last = MathPosition(editor.document.nodes[children[1]].id, 2)
    editor.set_caret(last)
    editor.set_caret(first, True)
    assert_equal(editor.copy_text(), "frac(def, gh)")
    editor.delete()
    assert_equal(editor.document.text(), "frac(abc, ijkl)")
    editor.insert("X")
    assert_equal(editor.document.text(), "frac(abcX, ijkl)")

    editor = MathEditorState("frac(abcdef, ghijkl)")
    children = editor.document.nodes[editor.document.root].children.copy()
    editor.set_caret(MathPosition(editor.document.nodes[children[0]].id, 3))
    editor.set_caret(MathPosition(editor.document.nodes[children[1]].id, 2), True)
    editor.command(MathCommand.GROUP)
    assert_equal(editor.document.text(), 'frac(row(abc, group("(", ")", frac(def, gh))), ijkl)')

def check_matrix_ranges() raises:
    var editor = MathEditorState("matrix(row(ab, cd), row(ef, gh))")
    var rows = editor.document.nodes[editor.document.root].children.copy()
    var first = editor.document.nodes[rows[0]].children[0]
    var last = editor.document.nodes[rows[1]].children[1]
    editor.set_caret(MathPosition(editor.document.nodes[first].id, 1))
    editor.set_caret(MathPosition(editor.document.nodes[last].id, 1), True)
    assert_equal(editor.copy_text(), "matrix(row(b, cd), row(ef, g))")
    editor.delete()
    assert_equal(editor.document.text(), "matrix(row(a, ?), row(?, h))")
    editor.document.validate()

def check_structural_navigation() raises:
    var editor = MathEditorState("row(a, frac(b, c))")
    var root = editor.document.root
    var children = editor.document.nodes[root].children.copy()
    var fraction = children[1]
    var slots = editor.document.nodes[fraction].children.copy()
    var stops = List[MathPosition]()
    stops.append(MathPosition(editor.document.nodes[root].id, 0))
    stops.append(MathPosition(editor.document.nodes[children[0]].id, 0))
    stops.append(MathPosition(editor.document.nodes[children[0]].id, 1))
    stops.append(MathPosition(editor.document.nodes[fraction].id, 0))
    stops.append(MathPosition(editor.document.nodes[slots[0]].id, 0))
    stops.append(MathPosition(editor.document.nodes[slots[0]].id, 1))
    stops.append(MathPosition(editor.document.nodes[slots[1]].id, 0))
    stops.append(MathPosition(editor.document.nodes[slots[1]].id, 1))
    stops.append(MathPosition(editor.document.nodes[fraction].id, 1))
    stops.append(MathPosition(editor.document.nodes[root].id, 1))
    editor.set_caret(stops[0])
    for i in range(1, len(stops)):
        editor.horizontal(1)
        assert_equal(editor.caret.id, stops[i].id)
        assert_equal(editor.caret.offset, stops[i].offset)
    for i in range(len(stops)-1):
        editor.horizontal(-1)
        var expected = stops[len(stops)-i-2]
        assert_equal(editor.caret.id, expected.id)
        assert_equal(editor.caret.offset, expected.offset)
    editor.set_caret(MathPosition(editor.document.nodes[fraction].id, 0))
    editor.set_caret(MathPosition(editor.document.nodes[fraction].id, 1), True)
    assert_equal(editor.selected, editor.document.nodes[fraction].id)
    editor.horizontal(-1, True)
    assert_equal(editor.selected, -1)
    assert_equal(editor.selection_anchor.id, editor.document.nodes[fraction].id)
    assert_equal(editor.selection_anchor.offset, 0)
    assert_equal(editor.caret.id, editor.document.nodes[slots[1]].id)
    assert_equal(editor.caret.offset, 1)

def check_boundary_only_and_hole_ranges() raises:
    var editor = MathEditorState("frac(a, b)")
    var root = editor.document.root
    var numerator = editor.document.nodes[root].children[0]
    editor.set_caret(MathPosition(editor.document.nodes[root].id, 0))
    editor.set_caret(MathPosition(editor.document.nodes[numerator].id, 0), True)
    var revision = editor.document.revision
    var history = len(editor.undo_stack)
    assert_equal(len(editor.range_spans()), 0)
    editor.delete()
    assert_equal(editor.document.text(), "frac(a, b)")
    assert_equal(editor.document.revision, revision)
    assert_equal(len(editor.undo_stack), history)
    assert_true(not editor.has_range_selection())

    var row = MathEditorState("row(a, ?, b)")
    var hole = row.document.nodes[row.document.root].children[1]
    var id = row.document.nodes[hole].id
    row.set_caret(MathPosition(id, -1))
    row.set_caret(MathPosition(id, 0), True)
    assert_equal(row.selected, id)
    assert_equal(len(row.range_spans()), 1)
    assert_equal(row.copy_text(), "?")
    row.horizontal(-1, True)
    assert_equal(row.selected, -1)
    assert_true(not row.has_range_selection())
    row.horizontal(1, True)
    assert_equal(row.selected, id)
    row.delete()
    assert_equal(row.document.text(), "row(a, b)")
    row.command(MathCommand.UNDO)
    assert_equal(row.selected, id)
    assert_equal(row.selection_anchor.offset, -1)
    assert_equal(row.caret.offset, 0)

    var optional = MathEditorState("scripts(a, ?, empty(), ?, ?)")
    hole = optional.document.nodes[optional.document.root].children[2]
    id = optional.document.nodes[hole].id
    optional.set_caret(MathPosition(id, -2))
    optional.set_caret(MathPosition(id, 0), True)
    optional.delete()
    assert_equal(optional.document.text(), "scripts(a, ?, ?, ?, ?)")

    var required = MathEditorState("frac(?, b)")
    hole = required.document.nodes[required.document.root].children[0]
    id = required.document.nodes[hole].id
    required.set_caret(MathPosition(id, -1))
    required.set_caret(MathPosition(id, 0), True)
    revision = required.document.revision
    required.delete()
    assert_equal(required.document.text(), "frac(?, b)")
    assert_equal(required.document.revision, revision)
    required.set_caret(MathPosition(id, -1))
    required.set_caret(MathPosition(id, 0), True)
    required.insert("x")
    assert_equal(required.document.text(), "frac(x, b)")

def check_optional_start_replacement() raises:
    var editor = MathEditorState("scripts(a, empty(), bc, ?, ?)")
    var slots = editor.document.nodes[editor.document.root].children.copy()
    editor.set_caret(MathPosition(editor.document.nodes[slots[1]].id, 0))
    editor.set_caret(MathPosition(editor.document.nodes[slots[2]].id, 1), True)
    editor.insert("X")
    assert_equal(editor.document.text(), "scripts(a, X, c, ?, ?)")

    editor = MathEditorState("scripts(a, empty(), bc, ?, ?)")
    slots = editor.document.nodes[editor.document.root].children.copy()
    editor.set_caret(MathPosition(editor.document.nodes[slots[1]].id, 0))
    editor.set_caret(MathPosition(editor.document.nodes[slots[2]].id, 1), True)
    editor.paste("frac(x, y)")
    assert_equal(editor.document.text(), "scripts(a, frac(x, y), c, ?, ?)")

    editor = MathEditorState("scripts(a, empty(), bc, ?, ?)")
    slots = editor.document.nodes[editor.document.root].children.copy()
    editor.set_caret(MathPosition(editor.document.nodes[slots[1]].id, 0))
    editor.set_caret(MathPosition(editor.document.nodes[slots[2]].id, 1), True)
    editor.command(MathCommand.GROUP)
    assert_equal(editor.document.text(), 'scripts(a, group("(", ")", scripts(?, empty(), b, ?, ?)), c, ?, ?)')

    editor = MathEditorState("scripts(a, row(x, y), bc, ?, ?)")
    slots = editor.document.nodes[editor.document.root].children.copy()
    var first = editor.document.nodes[slots[1]].children[0]
    editor.set_caret(MathPosition(editor.document.nodes[first].id, 0))
    editor.set_caret(MathPosition(editor.document.nodes[slots[2]].id, 1), True)
    editor.insert("X")
    assert_equal(editor.document.text(), "scripts(a, X, c, ?, ?)")

def check_left_script_navigation() raises:
    var editor = MathEditorState("scripts(x, i, n, u, o, a, b)")
    var root = editor.document.root
    var children = editor.document.nodes[root].children.copy()
    var order = [ScriptSlot.LEFT_SUB, ScriptSlot.LEFT_SUPER, ScriptSlot.BASE,
                 ScriptSlot.SUB, ScriptSlot.SUPER, ScriptSlot.UNDER, ScriptSlot.OVER]
    var stops = List[MathPosition]()
    stops.append(editor.edge_position())
    for slot in order:
        stops.append(MathPosition(editor.document.nodes[children[slot]].id, 0))
        stops.append(MathPosition(editor.document.nodes[children[slot]].id, 1))
    stops.append(editor.edge_position(True))
    editor.set_caret(stops[0])
    for i in range(1, len(stops)):
        editor.horizontal(1, True)
        assert_equal(editor.caret.id, stops[i].id)
        assert_equal(editor.caret.offset, stops[i].offset)
        assert_true(editor.position_order(stops[i-1]) < editor.position_order(editor.caret))
    assert_equal(editor.selected, editor.document.nodes[root].id)
    for i in range(len(stops)-1):
        editor.horizontal(-1, True)
        var expected = stops[len(stops)-i-2]
        assert_equal(editor.caret.id, expected.id)
        assert_equal(editor.caret.offset, expected.offset)
    assert_true(not editor.has_range_selection())
    editor.focus(root)
    assert_equal(editor.caret.id, editor.document.nodes[children[ScriptSlot.LEFT_SUB]].id)
    editor.focus(root, True)
    assert_equal(editor.caret.id, editor.document.nodes[children[ScriptSlot.OVER]].id)
    assert_equal(editor.caret.offset, 1)

    var holes = MathEditorState("scripts(x, empty(), ?, ?, ?, empty(), empty())")
    root = holes.document.root
    children = holes.document.nodes[root].children.copy()
    var hole_order = [ScriptSlot.LEFT_SUB, ScriptSlot.LEFT_SUPER, ScriptSlot.SUB]
    holes.set_caret(holes.edge_position())
    for slot in hole_order:
        holes.command(MathCommand.NEXT_HOLE)
        assert_equal(holes.caret.id, holes.document.nodes[children[slot]].id)
    holes.command(MathCommand.NEXT_HOLE)
    assert_equal(holes.caret.id, holes.document.nodes[children[ScriptSlot.LEFT_SUB]].id)
    holes.command(MathCommand.PREVIOUS_HOLE)
    assert_equal(holes.caret.id, holes.document.nodes[children[ScriptSlot.SUB]].id)

    # Absent slots have no position and horizontal traversal skips them.
    var absent = MathEditorState("scripts(x, ?, ?, ?, ?, ?, n)")
    root = absent.document.root
    children = absent.document.nodes[root].children.copy()
    for slot in [ScriptSlot.LEFT_SUB, ScriptSlot.SUB, ScriptSlot.SUPER, ScriptSlot.UNDER, ScriptSlot.OVER]:
        assert_equal(absent.position_order(MathPosition(absent.document.nodes[children[slot]].id)), -1)
    absent.focus(root)
    assert_equal(absent.caret.id, absent.document.nodes[children[ScriptSlot.LEFT_SUPER]].id)
    absent.horizontal(1)
    absent.horizontal(1)
    assert_equal(absent.caret.id, absent.document.nodes[children[ScriptSlot.BASE]].id)
    assert_equal(absent.caret.offset, 0)
    absent.horizontal(-1)
    assert_equal(absent.caret.id, absent.document.nodes[children[ScriptSlot.LEFT_SUPER]].id)
    assert_equal(absent.caret.offset, 1)

def check_left_script_ranges() raises:
    var editor = MathEditorState("scripts(ab, ?, ?, ?, ?, ij, kl)")
    var root = editor.document.root
    var children = editor.document.nodes[root].children.copy()
    var first = MathPosition(editor.document.nodes[children[ScriptSlot.LEFT_SUB]].id, 1)
    var last = MathPosition(editor.document.nodes[children[ScriptSlot.BASE]].id, 1)
    editor.set_caret(last)
    editor.set_caret(first, True)
    assert_equal(editor.selection_first().id, first.id)
    assert_equal(editor.copy_text(), "scripts(a, ?, ?, ?, ?, j, kl)")
    var spans = editor.range_spans()
    assert_equal(len(spans), 3)
    assert_equal(spans[0].id, first.id)
    assert_equal(spans[1].id, editor.document.nodes[children[ScriptSlot.LEFT_SUPER]].id)
    assert_equal(spans[2].id, last.id)
    editor.command(MathCommand.TEXT)
    editor.command(MathCommand.TEXT)
    assert_equal(editor.selection_anchor.id, last.id)
    assert_equal(editor.caret.id, first.id)
    assert_equal(editor.copy_text(), "scripts(a, ?, ?, ?, ?, j, kl)")
    editor.delete()
    assert_equal(editor.document.text(), "scripts(b, ?, ?, ?, ?, i, ?)")
    editor.document.validate()
    editor.command(MathCommand.UNDO)
    assert_equal(editor.document.text(), "scripts(ab, ?, ?, ?, ?, ij, kl)")
    assert_equal(editor.selection_anchor.id, last.id)
    assert_equal(editor.caret.id, first.id)
    assert_equal(editor.copy_text(), "scripts(a, ?, ?, ?, ?, j, kl)")

def assert_position(actual: MathPosition, expected: MathPosition) raises:
    assert_equal(actual.id, expected.id)
    assert_equal(actual.offset, expected.offset)

def assert_editor_state(actual: MathEditorState, expected: MathEditorState) raises:
    assert_equal(actual.document.text(), expected.document.text())
    assert_position(actual.caret, expected.caret)
    assert_position(actual.selection_anchor, expected.selection_anchor)
    assert_equal(actual.selected, expected.selected)
    assert_equal(actual.text_mode, expected.text_mode)

def assert_history(mut editor: MathEditorState, before: MathEditorState) raises:
    var after = editor.copy()
    editor.document.validate()
    assert_equal(editor.document.revision, before.document.revision + 1)
    editor.command(MathCommand.UNDO)
    editor.document.validate()
    assert_editor_state(editor, before)
    assert_equal(editor.document.revision, before.document.revision + 2)
    editor.command(MathCommand.REDO)
    editor.document.validate()
    assert_editor_state(editor, after)
    assert_equal(editor.document.revision, before.document.revision + 3)

def assert_no_edit(actual: MathEditorState, before: MathEditorState) raises:
    assert_equal(actual.document.text(), before.document.text())
    assert_equal(actual.document.revision, before.document.revision)
    assert_equal(len(actual.undo_stack), len(before.undo_stack))
    assert_equal(len(actual.redo_stack), len(before.redo_stack))
    actual.document.validate()

def check_grapheme_and_token_deletion() raises:
    for notation in ["a👩🏽‍💻b", "aéb"]:
        for forward in [False, True]:
            var editor = MathEditorState(notation)
            var id = editor.caret.id
            editor.set_caret(MathPosition(id, 1 if forward else notation.count_codepoints() - 1))
            var before = editor.copy()
            editor.delete(forward)
            assert_equal(editor.document.text(), "ab")
            assert_position(editor.caret, MathPosition(id, 1))
            assert_equal(editor.selected, -1)
            assert_history(editor, before)

    for backward_range in [False, True]:
        for forward_delete in [False, True]:
            var editor = MathEditorState("abcd")
            var id = editor.caret.id
            editor.set_caret(MathPosition(id, 3 if backward_range else 1))
            editor.set_caret(MathPosition(id, 1 if backward_range else 3), True)
            assert_equal(editor.copy_text(), "bc")
            var before = editor.copy()
            editor.delete(forward_delete)
            assert_equal(editor.document.text(), "ad")
            assert_position(editor.caret, MathPosition(id, 1))
            assert_history(editor, before)

def check_fraction_deletion_steps() raises:
    for forward in [False, True]:
        var editor = MathEditorState("frac(a, b)")
        var root = editor.document.root
        var fraction = editor.document.nodes[root].id
        var denominator = editor.document.nodes[root].children[1]
        var slot = editor.document.nodes[denominator].id
        editor.set_caret(MathPosition(slot, 0 if forward else 1))
        var filled = editor.copy()
        editor.delete(forward)
        assert_equal(editor.document.text(), "frac(a, ?)")
        assert_position(editor.caret, MathPosition(slot))
        assert_equal(editor.selected, -1)
        assert_history(editor, filled)

        var cleared = editor.copy()
        editor.delete(forward)
        assert_no_edit(editor, cleared)
        assert_equal(editor.selected, fraction)
        assert_equal(editor.copy_text(), "frac(a, ?)")
        var highlighted = editor.copy()
        editor.delete(forward)
        assert_equal(editor.document.text(), "?")
        assert_position(editor.caret, MathPosition(fraction))
        assert_equal(editor.selected, -1)
        assert_history(editor, highlighted)

    var editor = MathEditorState("frac(ab, cd)")
    var root = editor.document.root
    var denominator = editor.document.nodes[root].children[1]
    var start = MathPosition(editor.document.nodes[denominator].id)
    editor.set_caret(start)
    var before = editor.copy()
    editor.delete()
    assert_no_edit(editor, before)
    assert_equal(editor.selected, editor.document.nodes[root].id)
    editor.set_caret(start)
    editor.delete(True)
    assert_equal(editor.document.text(), "frac(ab, d)")
    assert_position(editor.caret, start)
    assert_history(editor, before)

def check_optional_deletion() raises:
    var editor = MathEditorState("scripts(x, i, n, ?, ?)")
    var root = editor.document.root
    var slots = editor.document.nodes[root].children.copy()
    var exponent = editor.document.nodes[slots[ScriptSlot.SUPER]].id
    editor.set_caret(MathPosition(exponent, 1))
    var filled = editor.copy()
    editor.delete()
    assert_equal(editor.document.text(), "scripts(x, i, empty(), ?, ?)")
    assert_position(editor.caret, MathPosition(exponent))
    assert_history(editor, filled)
    var empty = editor.copy()
    editor.command(MathCommand.EXIT)
    assert_position(editor.caret, editor.edge_position(True))
    editor.horizontal(-1)
    editor.horizontal(-1)
    assert_position(editor.caret, MathPosition(exponent))
    assert_no_edit(editor, empty)
    editor.delete()
    assert_equal(editor.selected, exponent)
    assert_no_edit(editor, empty)
    var selected = editor.copy()
    editor.delete(True)
    assert_equal(editor.document.text(), "scripts(x, i, ?, ?, ?)")
    assert_equal(editor.position_order(MathPosition(exponent)), -1)
    assert_position(editor.caret, editor.edge_position(True))
    assert_history(editor, selected)
    editor.horizontal(-1)
    assert_position(editor.caret, MathPosition(editor.document.nodes[slots[ScriptSlot.SUB]].id, 1))

    var radical = MathEditorState("root(3, x)")
    var degree = radical.document.nodes[radical.document.root].children[0]
    radical.focus(degree, True)
    var with_degree = radical.copy()
    radical.delete()
    assert_equal(radical.document.text(), "root(empty(), x)")
    assert_position(radical.caret, MathPosition(radical.document.nodes[degree].id))
    assert_history(radical, with_degree)
    var cleared = radical.copy()
    radical.command(MathCommand.EXIT)
    assert_position(radical.caret, radical.edge_position(True))
    assert_no_edit(radical, cleared)

def check_highlight_owner() raises:
    for notation in ["sum(i, lo, hi, body)", "frac(integral(x, lo, hi, body), d)", "frac(ab, frac(cd, ef))"]:
        var editor = MathEditorState(notation)
        var owner = editor.document.root
        if notation.startswith("frac("):
            var child = 0 if notation.startswith("frac(integral") else 1
            owner = editor.document.nodes[owner].children[child]
        var lower = editor.document.nodes[owner].children[1]
        editor.focus(lower)
        var before = editor.copy()
        editor.delete()
        assert_no_edit(editor, before)
        assert_equal(editor.selected, editor.document.nodes[owner].id)
        assert_equal(editor.copy_text(), editor.document.print_node(owner))
        editor.horizontal(1)
        assert_equal(editor.selected, -1)
        assert_position(editor.caret, MathPosition(editor.document.nodes[owner].id, 1))
        assert_no_edit(editor, before)

def check_held_deletion_at_seams() raises:
    for key in [KEY_BACKSPACE, KEY_DELETE]:
        var editor = MathEditorState("row(a, frac(x, y), b)")
        var items = editor.document.nodes[editor.document.root].children.copy()
        var left = MathPosition(editor.document.nodes[items[0]].id, 1)
        var right = MathPosition(editor.document.nodes[items[2]].id)
        editor.set_caret(right if key == KEY_BACKSPACE else left)
        var before = editor.copy()
        var hold = MathDeleteHold()
        hold.delete(editor, key, False)
        assert_equal(editor.selected, editor.document.nodes[items[1]].id)
        assert_no_edit(editor, before)
        var highlighted = editor.copy()
        for _ in range(2):
            hold.delete(editor, key, True)
            assert_editor_state(editor, highlighted)
            assert_no_edit(editor, highlighted)
        hold.delete(editor, key, False)
        assert_equal(editor.document.text(), "row(a, b)")
        assert_position(editor.caret, left)
        var removed = editor.copy()
        hold.delete(editor, key, True)
        assert_editor_state(editor, removed)
        assert_no_edit(editor, removed)
        assert_history(editor, highlighted)

    for key in [KEY_BACKSPACE, KEY_DELETE]:
        var editor = MathEditorState("frac(a, bc)")
        var cells = editor.document.nodes[editor.document.root].children.copy()
        var start = MathPosition(editor.document.nodes[cells[1]].id, 2 if key == KEY_BACKSPACE else 0)
        editor.set_caret(start)
        var hold = MathDeleteHold()
        hold.delete(editor, key, False)
        hold.delete(editor, key, True)
        assert_equal(editor.document.text(), "frac(a, ?)")
        var empty = editor.copy()
        hold.delete(editor, key, True)
        assert_editor_state(editor, empty)
        assert_no_edit(editor, empty)

def check_cross_slot_deletion() raises:
    for reverse in [False, True]:
        var editor = MathEditorState("frac(ab, cd)")
        var slots = editor.document.nodes[editor.document.root].children.copy()
        var first = MathPosition(editor.document.nodes[slots[0]].id, 1)
        var last = MathPosition(editor.document.nodes[slots[1]].id, 1)
        var anchor = last if reverse else first
        var focus = first if reverse else last
        editor.set_caret(anchor)
        var before_selection = editor.copy()
        for _ in range(3):
            editor.horizontal(-1 if reverse else 1, True)
        assert_position(editor.caret, focus)
        assert_position(editor.selection_anchor, anchor)
        assert_equal(editor.copy_text(), "frac(b, c)")
        var spans = editor.range_spans()
        assert_equal(len(spans), 2)
        assert_equal(spans[0].id, first.id)
        assert_equal(spans[0].start, 1)
        assert_equal(spans[0].end, 2)
        assert_equal(spans[1].id, last.id)
        assert_equal(spans[1].start, 0)
        assert_equal(spans[1].end, 1)
        assert_no_edit(editor, before_selection)
        var before_delete = editor.copy()
        editor.delete(reverse)
        assert_equal(editor.document.text(), "frac(a, d)")
        assert_position(editor.caret, first)
        assert_equal(len(editor.range_spans()), 0)
        assert_history(editor, before_delete)

def check_fraction_template_persistence() raises:
    var editor = MathEditorState("abcd")
    var initial = editor.caret.id
    editor.set_caret(MathPosition(initial, 3))
    editor.set_caret(MathPosition(initial, 1), True)
    var before = editor.copy()
    editor.command(MathCommand.FRACTION)
    assert_equal(editor.document.text(), "row(a, frac(bc, ?), d)")
    var fraction = editor.document.nodes[editor.document.root].children[1]
    var slots = editor.document.nodes[fraction].children.copy()
    var denominator = MathPosition(editor.document.nodes[slots[1]].id)
    assert_position(editor.caret, denominator)
    var template = editor.copy()
    editor.command(MathCommand.EXIT)
    editor.focus(slots[0])
    editor.command(MathCommand.NEXT_HOLE)
    assert_position(editor.caret, denominator)
    assert_no_edit(editor, template)
    assert_history(editor, before)

    editor.insert("p")
    var filled = editor.copy()
    editor.delete()
    assert_history(editor, filled)
    assert_position(editor.caret, denominator)
    var reopened = MathEditorState()
    reopened.load_text(editor.save_text())
    assert_equal(reopened.document.text(), "row(a, frac(bc, ?), d)")
    var saved_fraction = reopened.document.nodes[reopened.document.root].children[1]
    var saved_denominator = reopened.document.nodes[saved_fraction].children[1]
    var reloaded = reopened.copy()
    reopened.command(MathCommand.NEXT_HOLE)
    assert_position(reopened.caret, MathPosition(reopened.document.nodes[saved_denominator].id))
    assert_no_edit(reopened, reloaded)
    reopened.delete()
    assert_equal(reopened.selected, reopened.document.nodes[saved_fraction].id)
    assert_no_edit(reopened, reloaded)

def assert_round_trip(mut editor: MathEditorState, stops: List[MathPosition]) raises:
    editor.set_caret(stops[0])
    var before = editor.copy()
    editor.horizontal(-1)
    assert_position(editor.caret, stops[0])
    for i in range(1, len(stops)):
        editor.horizontal(1)
        assert_position(editor.caret, stops[i])
    editor.horizontal(1)
    assert_position(editor.caret, stops[len(stops) - 1])
    for i in range(len(stops) - 1):
        editor.horizontal(-1)
        assert_position(editor.caret, stops[len(stops) - i - 2])
    assert_editor_state(editor, before)
    assert_no_edit(editor, before)

def check_radical_walk() raises:
    var editor = MathEditorState("root(?, x)")
    var root = editor.document.root
    var slots = editor.document.nodes[root].children.copy()
    var radicand = editor.document.nodes[slots[1]].id
    var index = editor.document.nodes[slots[0]].id
    var square: List[MathPosition] = [editor.edge_position(), MathPosition(radicand), MathPosition(radicand, 1), editor.edge_position(True)]
    assert_round_trip(editor, square)
    assert_equal(editor.position_order(MathPosition(index)), -1)
    editor.focus(slots[1])
    var before_add = editor.copy()
    editor.command(MathCommand.ADD_COMPLEMENT)
    assert_equal(editor.document.text(), "root(empty(), x)")
    assert_position(editor.caret, MathPosition(index))
    assert_history(editor, before_add)
    var indexed: List[MathPosition] = [
        square[0], MathPosition(index, -1), MathPosition(index), MathPosition(index, -2),
        square[1], square[2], square[3],
    ]
    assert_round_trip(editor, indexed)
    editor.select(slots[0])
    var before_remove = editor.copy()
    editor.delete()
    assert_equal(editor.document.text(), "root(?, x)")
    assert_history(editor, before_remove)
    assert_round_trip(editor, square)

def check_rejected_replacement_history() raises:
    var prefix = String("")
    for _ in range(MAX_TOKEN_BYTES - 1):
        prefix += "a"
    for reverse in [False, True]:
        var editor = MathEditorState(String("frac(", prefix, "b, cd)"))
        var slots = editor.document.nodes[editor.document.root].children.copy()
        var first = MathPosition(editor.document.nodes[slots[0]].id, MAX_TOKEN_BYTES - 1)
        var last = MathPosition(editor.document.nodes[slots[1]].id, 1)
        editor.set_caret(last if reverse else first)
        editor.set_caret(first if reverse else last, True)
        var before = editor.copy()
        editor.delete()
        var deleted = editor.copy()
        editor.command(MathCommand.UNDO)
        assert_editor_state(editor, before)
        var rejected = False
        try:
            editor.insert("日")
        except err:
            rejected = "Math token byte limit" in String(err)
        assert_true(rejected)
        assert_editor_state(editor, before)
        assert_equal(len(editor.redo_stack), 1)
        editor.command(MathCommand.REDO)
        assert_editor_state(editor, deleted)
        editor.command(MathCommand.UNDO)
        editor.insert("x")
        assert_equal(len(editor.redo_stack), 0)
        assert_equal(editor.document.text(), String("frac(", prefix, "x, d)"))

def check_source_rejection_history() raises:
    var editor = MathEditorState("a")
    editor.command(MathCommand.TEXT)
    for _ in range(100):
        editor.insert("x")
    assert_equal(len(editor.undo_stack), 100)
    # At capacity a failed parse must not evict the oldest snapshot. With a
    # pending redo it must not abandon the branch, either.
    for pending in [False, True]:
        if pending:
            editor.command(MathCommand.UNDO)
        var before = editor.copy()
        editor.begin()
        editor.source.set_text("a\x00b")
        var rejected = False
        try:
            editor.parse_source()
        except:
            rejected = True
        assert_true(rejected)
        assert_editor_state(editor, before)
        assert_equal(editor.source.text, before.source.text)
        assert_equal(len(editor.undo_stack), len(before.undo_stack))
        assert_equal(len(editor.redo_stack), len(before.redo_stack))
    editor.command(MathCommand.REDO)
    assert_equal(editor.source.text.count_codepoints(), 101)
    for _ in range(100):
        editor.command(MathCommand.UNDO)
    assert_equal(editor.source.text, "a")
    assert_true(editor.text_mode)

def check_rejected_text_toggle() raises:
    var editor = MathEditorState("a")
    for _ in range(99):
        editor.insert("x")
    # Simulate a token accepted by the 2D editor that cannot be parsed as
    # source. A failed mode switch must leave all 100 undo steps available.
    editor.begin()
    var index = editor.index()
    editor.document.nodes[index].text = "a\x00b"
    editor.caret.offset = 3
    editor.commit()
    var before = editor.copy()
    var rejected = False
    try:
        editor.command(MathCommand.TEXT)
    except err:
        rejected = "Math text size/NUL limit" in String(err)
    assert_true(rejected)
    assert_editor_state(editor, before)
    assert_equal(len(editor.undo_stack), 100)
    assert_equal(editor.source.text, before.source.text)
    for _ in range(100):
        editor.command(MathCommand.UNDO)
    assert_equal(editor.document.text(), "a")
    assert_equal(len(editor.redo_stack), 100)

def check_no_op_deletion_with_redo() raises:
    for notation in ["abc", "?"]:
        for forward in [False, True]:
            if notation == "abc" and not forward:
                continue
            var editor = MathEditorState(notation)
            editor.focus(editor.document.root, True)
            editor.insert("x")
            editor.command(MathCommand.UNDO)
            assert_equal(len(editor.redo_stack), 1)
            var before = editor.copy()
            editor.delete(forward)
            assert_editor_state(editor, before)
            assert_no_edit(editor, before)
            var pending = editor.copy()
            assert_true(pending.apply_fragment("y", before.caret.id, before.document.revision))
            editor.command(MathCommand.REDO)
            assert_equal(editor.document.text(), "abcx" if notation == "abc" else "x")
            editor.document.validate()

def check_nested_fraction_walk() raises:
    var notation = "frac(frac(a, b), c)"
    var editor = MathEditorState(notation)
    var outer_slots = editor.document.nodes[editor.document.root].children.copy()
    var inner = editor.document.nodes[outer_slots[0]].id
    var inner_slots = editor.document.nodes[outer_slots[0]].children.copy()
    var a = editor.document.nodes[inner_slots[0]].id
    var b = editor.document.nodes[inner_slots[1]].id
    var c = editor.document.nodes[outer_slots[1]].id
    var stops: List[MathPosition] = [
        editor.edge_position(), MathPosition(inner), MathPosition(a), MathPosition(a, 1),
        MathPosition(b), MathPosition(b, 1), MathPosition(inner, 1), MathPosition(c),
        MathPosition(c, 1), editor.edge_position(True),
    ]
    assert_round_trip(editor, stops)

    for from_right in [False, True]:
        var first = stops[len(stops) - 1] if from_right else stops[0]
        var direction = -1 if from_right else 1
        editor.set_caret(first)
        var before = editor.copy()
        var highlights = List[String]()
        for step in range(1, len(stops)):
            editor.horizontal(direction, True)
            var expected = stops[len(stops) - step - 1] if from_right else stops[step]
            assert_position(editor.caret, expected)
            assert_position(editor.selection_anchor, first)
            var direct = before.copy()
            direct.set_caret(expected, True)
            assert_editor_state(editor, direct)
            assert_equal(editor.copy_text(), direct.copy_text())
            highlights.append(editor.copy_text())
        assert_equal(editor.selected, first.id)
        assert_equal(editor.copy_text(), notation)
        for step in range(len(stops) - 2):
            editor.horizontal(-direction, True)
            var expected = stops[step + 1] if from_right else stops[len(stops) - step - 2]
            assert_position(editor.caret, expected)
            assert_position(editor.selection_anchor, first)
            assert_equal(editor.copy_text(), highlights[len(highlights) - step - 2])
        editor.horizontal(-direction, True)
        assert_position(editor.caret, first)
        assert_true(not editor.has_range_selection())
        assert_equal(editor.selected, -1)
        assert_no_edit(editor, before)

        var before_insert = editor.copy()
        editor.insert("p")
        assert_equal(editor.document.text(), "row(frac(frac(a, b), c), p)" if from_right
                                             else "row(p, frac(frac(a, b), c))")
        assert_history(editor, before_insert)
        editor.command(MathCommand.UNDO)

def check_single_script_navigation() raises:
    var editor = MathEditorState("x")
    editor.focus(editor.document.root, True)
    editor.command(MathCommand.SUPER)
    assert_equal(editor.document.text(), "scripts(x, ?, empty(), ?, ?)")
    var root = editor.document.root
    var slots = editor.document.nodes[root].children.copy()
    var base = editor.document.nodes[slots[ScriptSlot.BASE]].id
    var exponent = editor.document.nodes[slots[ScriptSlot.SUPER]].id
    var stops: List[MathPosition] = [
        editor.edge_position(), MathPosition(base), MathPosition(base, 1), MathPosition(exponent, -1),
        MathPosition(exponent), MathPosition(exponent, -2), editor.edge_position(True),
    ]
    assert_round_trip(editor, stops)
    var before = editor.copy()
    for command in [MathCommand.NEXT_HOLE, MathCommand.PREVIOUS_HOLE, MathCommand.EXIT]:
        editor.command(command)
        assert_position(editor.caret, editor.edge_position(True) if command == MathCommand.EXIT else MathPosition(exponent))
        for role in range(len(slots)):
            assert_equal(editor.document.slot_exists(root, role), role == ScriptSlot.BASE or role == ScriptSlot.SUPER)
        assert_equal(editor.save_text(), before.save_text())
        assert_no_edit(editor, before)
    editor.horizontal(-1, True)
    assert_position(editor.caret, MathPosition(exponent, -2))
    assert_no_edit(editor, before)

def check_matrix_deletion_table() raises:
    for forward in [False, True]:
        var editor = MathEditorState("matrix(row(a, b), row(c, d))")
        var root = editor.document.root
        var row = editor.document.nodes[root].children[0]
        var left = editor.document.nodes[row].children[0]
        var right = editor.document.nodes[row].children[1]
        var left_pos = MathPosition(editor.document.nodes[left].id)
        var right_pos = MathPosition(editor.document.nodes[right].id)
        editor.set_caret(MathPosition(right_pos.id, 1 if forward else 0))
        var edge = editor.copy()
        editor.delete(forward)
        assert_editor_state(editor, edge)
        assert_no_edit(editor, edge)
        editor.select(right)
        var selected = editor.copy()
        editor.delete(forward)
        assert_equal(editor.document.text(), "matrix(row(a, ?), row(c, d))")
        assert_position(editor.caret, right_pos)
        assert_history(editor, selected)
        var cleared = editor.copy()
        editor.delete(forward)
        assert_editor_state(editor, cleared)
        assert_no_edit(editor, cleared)

        editor.select(row)
        selected = editor.copy()
        editor.delete(forward)
        assert_equal(editor.document.text(), "matrix(row(?, ?), row(c, d))")
        assert_position(editor.caret, left_pos)
        assert_history(editor, selected)
        editor.command(MathCommand.REMOVE_ROW)
        assert_equal(editor.document.text(), "matrix(row(c, d))")
        editor.set_caret(editor.edge_position())
        editor.set_caret(editor.edge_position(True), True)
        assert_equal(editor.selected, editor.document.nodes[root].id)
        selected = editor.copy()
        editor.delete(forward)
        assert_equal(editor.document.text(), "?")
        assert_position(editor.caret, MathPosition(selected.selected))
        assert_history(editor, selected)

    var nested = MathEditorState("matrix(row(frac(ab, cd), e))")
    var row = nested.document.nodes[nested.document.root].children[0]
    var fraction = nested.document.nodes[row].children[0]
    nested.focus(nested.document.nodes[fraction].children[1])
    var before = nested.copy()
    nested.delete()
    assert_equal(nested.selected, nested.document.nodes[fraction].id)
    assert_no_edit(nested, before)

def check_sibling_deletion_table() raises:
    for forward in [False, True]:
        var editor = MathEditorState("row(a, +, b, empty())")
        var items = editor.document.nodes[editor.document.root].children.copy()
        var left = MathPosition(editor.document.nodes[items[0]].id, 1)
        var right = MathPosition(editor.document.nodes[items[2]].id)
        var empty = editor.document.nodes[items[3]].id
        editor.set_caret(left if forward else right)
        var before = editor.copy()
        editor.delete(forward)
        assert_equal(editor.document.text(), "row(a, b, empty())")
        assert_position(editor.caret, left)
        var remaining = editor.document.nodes[editor.document.root].children.copy()
        assert_equal(editor.document.nodes[remaining[0]].id, left.id)
        assert_equal(editor.document.nodes[remaining[1]].id, right.id)
        assert_equal(editor.document.nodes[remaining[2]].id, empty)
        assert_history(editor, before)

def check_row_deletion_boundaries() raises:
    for forward in [False, True]:
        var editor = MathEditorState("matrix(row(row(a, b), c))")
        var structural_row = editor.document.nodes[editor.document.root].children[0]
        var cell = editor.document.nodes[structural_row].children[0]
        editor.focus(cell, forward)
        var edge = editor.copy()
        editor.delete(forward)
        assert_equal(editor.selected, -1)
        assert_editor_state(editor, edge)
        assert_no_edit(editor, edge)

        editor = MathEditorState("frac(row(a, b), c)")
        var fraction = editor.document.root
        var numerator = editor.document.nodes[fraction].children[0]
        editor.focus(numerator, forward)
        edge = editor.copy()
        editor.delete(forward)
        assert_equal(editor.selected, editor.document.nodes[fraction].id)
        assert_no_edit(editor, edge)

        # An inner sequence can also have ordinary siblings in an outer row.
        editor = MathEditorState("row(ab, row(c, d), ef)")
        var inner = editor.document.nodes[editor.document.root].children[1]
        editor.focus(inner, forward)
        edge = editor.copy()
        editor.delete(forward)
        assert_equal(editor.document.text(), "row(ab, row(c, d), f)" if forward else "row(a, row(c, d), ef)")
        assert_equal(editor.selected, -1)
        assert_history(editor, edge)

        editor = MathEditorState("row(a, b)")
        editor.focus(editor.document.root, forward)
        edge = editor.copy()
        editor.delete(forward)
        assert_equal(editor.selected, -1)
        assert_editor_state(editor, edge)
        assert_no_edit(editor, edge)

def main() raises:
    check_left_script_navigation()
    check_left_script_ranges()
    check_directed_ranges()
    check_fraction_ranges()
    check_matrix_ranges()
    check_structural_navigation()
    check_boundary_only_and_hole_ranges()
    check_optional_start_replacement()
    check_grapheme_and_token_deletion()
    check_fraction_deletion_steps()
    check_optional_deletion()
    check_highlight_owner()
    check_held_deletion_at_seams()
    check_cross_slot_deletion()
    check_fraction_template_persistence()
    check_radical_walk()
    check_no_op_deletion_with_redo()
    check_rejected_replacement_history()
    check_source_rejection_history()
    check_rejected_text_toggle()
    check_nested_fraction_walk()
    check_single_script_navigation()
    check_matrix_deletion_table()
    check_sibling_deletion_table()
    check_row_deletion_boundaries()
    print("PASS directed ranges, deletion, history, persistence, and exterior navigation")
