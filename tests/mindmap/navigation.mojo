"""Replay navigation, selection, folding and structural edits through map key events."""
from moxi import Event
from moxi.event import *
from moxi_mindmap.application import MindMapApp, MapMode
from moxi_mindmap.model import MindMapDocument, Side, Arrangement

def key(mut app: MindMapApp, code: Int, modifiers: Int = 0):
    var event = Event()
    event.kind = KEY_DOWN_KIND
    event.key = code
    event.modifiers = modifiers
    _ = app.dispatch(event)

def expect(app: MindMapApp, focus: Int, selected: List[Int]) raises:
    var actual = app.selected()
    if app.focus() != focus or len(actual) != len(selected):
        raise Error(String("Focus ", app.focus(), " expected ", focus, "; selected count ", len(actual), " expected ", len(selected)))
    for item in selected:
        if item not in actual or item not in app.layout.boxes:
            raise Error(String("Selection lacks visible topic ", item))

def main() raises:
    var doc = MindMapDocument("Root")
    var root = doc.root
    var left = doc.create(root, 0, "first left")
    var right = doc.create(root, 1, "right")
    var second = doc.create(root, 2, "second left")
    var third = doc.create(root, 3, "third left")
    doc.topics[doc.at(left)].side = Side.LEFT
    doc.topics[doc.at(second)].side = Side.LEFT
    doc.topics[doc.at(third)].side = Side.LEFT
    var a = doc.create(left, 0, "A")
    var b = doc.create(left, 1, "B")
    var c = doc.create(right, 0, "C")
    var app = MindMapApp(doc)
    app.select(a)
    app.select(left, True)
    key(app, 122, MOD_COMMAND)
    expect(app, left, [a, left])
    key(app, KEY_SPACE)
    expect(app, left, [left])
    key(app, KEY_SPACE)
    app.select(b)
    key(app, KEY_DOWN)
    expect(app, second, [second])
    app.select(root)
    var cousins = doc
    var other = cousins.create(second, 0, "Cousin")
    var adjacent = MindMapApp(cousins)
    adjacent.select(a)
    adjacent.select(b, True)
    key(adjacent, KEY_DOWN, MOD_SHIFT)
    expect(adjacent, other, [a, b, other])
    key(adjacent, KEY_UP, MOD_SHIFT)
    expect(adjacent, b, [a, b])
    adjacent.select(b)
    key(adjacent, KEY_DOWN)
    expect(adjacent, other, [other])
    key(adjacent, KEY_UP)
    expect(adjacent, b, [b])
    key(app, KEY_LEFT)
    expect(app, left, [left])
    key(app, KEY_DOWN)
    expect(app, second, [second])
    key(app, KEY_RIGHT)
    key(app, KEY_RIGHT)
    expect(app, right, [right])
    key(app, KEY_RIGHT)
    expect(app, c, [c])
    key(app, KEY_LEFT)
    key(app, KEY_LEFT)
    key(app, KEY_LEFT)
    expect(app, second, [second])
    key(app, KEY_UP)
    key(app, KEY_LEFT, MOD_SHIFT)
    expect(app, a, [a, left])
    key(app, KEY_RIGHT, MOD_SHIFT)
    expect(app, left, [left])
    key(app, KEY_DOWN, MOD_SHIFT)
    key(app, KEY_DOWN, MOD_SHIFT)
    expect(app, third, [left, second, third])
    key(app, KEY_DOWN, MOD_SHIFT)
    expect(app, third, [left, second, third])
    key(app, KEY_UP, MOD_SHIFT)
    expect(app, second, [left, second])
    key(app, KEY_DOWN, MOD_COMMAND)
    expect(app, second, [left, second])
    var ordered = app.doc.children(root)
    if ordered[len(ordered)-2] != left or ordered[len(ordered)-1] != second:
        raise Error("Multi-branch reorder failed")
    key(app, KEY_UP, MOD_COMMAND)
    key(app, KEY_DOWN)
    expect(app, third, [third])
    key(app, KEY_UP, MOD_SHIFT)
    var revision = app.history.generation
    key(app, KEY_LEFT, MOD_COMMAND)
    if app.history.generation != revision + 1 or app.doc.topics[app.doc.at(second)].parent != left or app.doc.topics[app.doc.at(third)].parent != left:
        raise Error("Group indent should reparent both left siblings in one edit")
    expect(app, second, [second, third])
    key(app, KEY_RIGHT, MOD_COMMAND)
    if app.doc.topics[app.doc.at(second)].parent != root or app.doc.branch_side(third) != Side.LEFT:
        raise Error("Group outdent must retain side")
    key(app, KEY_RIGHT, MOD_COMMAND)
    if app.doc.branch_side(second) != Side.RIGHT or app.doc.branch_side(third) != Side.RIGHT:
        raise Error("Cross-root move should move both branches")
    key(app, 122, MOD_COMMAND)
    if app.doc.branch_side(second) != Side.LEFT or app.doc.branch_side(third) != Side.LEFT:
        raise Error("Undo must restore both sides")
    expect(app, second, [second, third])
    app.select(left)
    key(app, KEY_SPACE)
    if a in app.layout.boxes:
        raise Error("Space should hide descendants")
    key(app, KEY_LEFT)
    expect(app, a, [a])
    key(app, KEY_DOWN)
    expect(app, b, [b])
    key(app, KEY_RIGHT)
    app.partial[left] = 1
    app.sync()
    key(app, KEY_LEFT)
    expect(app, a, [a])
    key(app, KEY_DOWN)
    expect(app, second, [second])
    app.select(left)
    key(app, KEY_ENTER)
    if app.mode != MapMode.EDIT or app.doc.branch_side(app.focus()) != Side.LEFT:
        raise Error("New left-side sibling should begin editing on same side")
    key(app, KEY_ESCAPE)
    app.select(left)
    key(app, KEY_TAB, MOD_SHIFT)
    if app.mode != MapMode.EDIT or app.doc.branch_side(app.focus()) != Side.LEFT or app.doc.topics[app.doc.at(left)].parent != app.focus():
        raise Error("Inserting a parent must retain the selected root branch side")
    key(app, KEY_ESCAPE)
    app.select(a)
    key(app, KEY_RIGHT)
    app.select(a)
    key(app, KEY_BACKSPACE)
    expect(app, left, [left])
    key(app, KEY_LEFT)
    expect(app, b, [b])
    key(app, KEY_X, MOD_COMMAND)
    expect(app, left, [left])
    key(app, KEY_V, MOD_COMMAND)
    if len(app.doc.children(left)) != 1 or app.doc.topics[app.doc.at(app.doc.children(left)[0])].text != "B":
        raise Error("Cut/paste should preserve branch text")
    key(app, 122, MOD_COMMAND)
    if len(app.doc.children(left)):
        raise Error("Undo paste should leave parent empty")
    expect(app, left, [left])
    key(app, 122, MOD_COMMAND | MOD_SHIFT)
    key(app, KEY_LEFT)
    if app.focus() == left:
        raise Error("Redo paste should restore navigable branch")
    app.select(left)
    key(app, KEY_SPACE)
    key(app, 97, MOD_COMMAND)
    if len(app.selected()) != len(app.layout.boxes):
        raise Error("Select all must use actual visible topics")
    var moved = MindMapApp(doc)
    moved.select(left)
    key(moved, KEY_SPACE)
    moved.select(c)
    moved.begin_move()
    moved.propose(left, len(moved.doc.children(left)))
    moved.finish_move()
    expect(moved, c, [c])
    key(moved, KEY_RIGHT)
    expect(moved, left, [left])
    key(moved, KEY_SPACE)
    if c in moved.layout.boxes:
        raise Error("A visible temporarily revealed branch must fold on the first Space")
    doc.arrangement = Arrangement.RIGHT_ONLY
    var one_side = MindMapApp(doc)
    key(one_side, KEY_LEFT)
    expect(one_side, root, [root])
    key(one_side, KEY_RIGHT)
    expect(one_side, left, [left])
    key(one_side, KEY_RIGHT)
    expect(one_side, a, [a])
    key(one_side, KEY_LEFT)
    expect(one_side, left, [left])
    print("PASS native map dispatch: two-sided and right-only navigation, selection, folding, multi-branch structural edits, undo, insertion and partial visibility")
