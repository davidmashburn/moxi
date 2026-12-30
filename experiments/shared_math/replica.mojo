"""Two local writers of a structured math document. No evaluator or source diff."""

from moxi_math import MathDocument, MathEditorState, MathKind, MathNode, MathPosition
from moxi_math.model import MAX_NODES, MAX_DEPTH
from moxi.text_boundary import clamp_text_boundary
from ymo.any import any_int, any_string
from ymo.doc import (
    Doc, Edit, manager, map_set_edit, transact, can_undo, can_redo, undo, redo,
)
from ymo.simulated import reconcile

comptime LEFT = 1
comptime RIGHT = 2
comptime SEED = 3
comptime PREVIEW = 4
comptime ROOT = "root"
comptime TREE = "math"
comptime MAP = "map"
# The seed occupies low IDs. Each editor allocates monotonically within its
# own range, including after undo. All IDs fit Ymo's signed integer encoding.
comptime STRIDE = 500_000_000
comptime INITIAL = "frac(row(scripts(x, ?, 2, ?, ?), +, 1), root(?, row(y, +, 1)))"


def _put(doc: Doc, mut changes: List[Edit], key: String, value: Int) raises:
    if not doc.map_has(key) or doc.map_get(key).number != value:
        changes.append(map_set_edit(key, any_int(value)))


def _text(doc: Doc, mut changes: List[Edit], key: String, value: String) raises:
    if (doc.map_get(key).text if doc.map_has(key) else String()) != value:
        changes.append(map_set_edit(key, any_string(value)))


def publish(mut doc: Doc, tree: MathDocument) raises -> Bool:
    """One undo group per canvas command. Sibling edges have independent keys."""
    var changes = List[Edit]()
    _put(doc, changes, ROOT, tree.nodes[tree.root].id)
    for node in tree.nodes:
        var key = String(node.id, "/")
        _put(doc, changes, key, node.kind.value)
        _text(doc, changes, key + "text", node.text)
        _text(doc, changes, key + "extra", node.extra)
        _put(doc, changes, key + "empty", Int(node.authored_empty))
        _put(doc, changes, key + "size", len(node.children))
        for slot in range(len(node.children)):
            _put(doc, changes, key + String(slot), tree.nodes[node.children[slot]].id)
    if not changes:
        return False
    _ = transact(doc, changes)
    return True


def _read(doc: Doc, mut tree: MathDocument, id: Int, depth: Int) raises -> Int:
    var key = String(id, "/")
    if depth > MAX_DEPTH or len(tree.nodes) >= MAX_NODES or not doc.map_has(key):
        raise Error("Invalid shared math edge")
    var node = MathNode(MathKind(doc.map_get(key).number), "", id)
    if doc.map_has(key + "text"):
        node.text = doc.map_get(key + "text").text
    if doc.map_has(key + "extra"):
        node.extra = doc.map_get(key + "extra").text
    node.authored_empty = doc.map_get(key + "empty").number != 0
    var index = len(tree.nodes)
    tree.nodes.append(node)
    for slot in range(doc.map_get(key + "size").number):
        var child = _read(doc, tree, doc.map_get(key + String(slot)).number, depth + 1)
        tree.nodes[index].children.append(child)
    return index


def materialize(doc: Doc) raises -> MathDocument:
    var tree = MathDocument()
    tree.nodes.clear()
    tree.root = _read(doc, tree, doc.map_get(ROOT).number, 0)
    tree.validate()
    return tree^


def seed_update(tree: MathDocument) raises -> List[UInt8]:
    var seed = Doc(SEED, TREE, MAP)
    _ = publish(seed, tree)
    return seed.encode_update()


def replica(author: Int, seed: List[UInt8]) raises -> Doc:
    var doc = Doc(author, TREE, MAP)
    doc.apply_update(seed)
    manager(doc, 0)
    return doc^


def _remap(tree: MathDocument, mut position: MathPosition) -> Bool:
    var i = tree.find_id(position.id)
    if i < 0:
        return False
    ref node = tree.nodes[i]
    if node.kind == MathKind.TOKEN or node.kind == MathKind.ERROR:
        position.offset = clamp_text_boundary(node.text, position.offset)
    elif node.kind == MathKind.HOLE:
        if position.offset > 0:
            position.offset = 0
    else:
        position.offset = min(1, max(0, position.offset))
    return True


def refresh(mut state: MathEditorState, var tree: MathDocument):
    """Keep the local caret and selection anchored to surviving node IDs."""
    tree.next_id = state.document.next_id
    tree.revision = state.document.revision + 1
    state.document = tree^
    state.source.set_text(state.document.text())
    if not _remap(state.document, state.caret) or state.position_order(state.caret) < 0:
        state.focus(state.document.root)
    elif state.selection_anchor.id >= 0 and (not _remap(state.document, state.selection_anchor) or state.position_order(state.selection_anchor) < 0):
        state.clear_selection()
    state.drag_id = -1
    state.drag_target = -1


def history(mut doc: Doc, mut state: MathEditorState, forward: Bool) raises -> Bool:
    if forward:
        if not can_redo(doc):
            return False
        redo(doc)
    else:
        if not can_undo(doc):
            return False
        undo(doc)
    try:
        refresh(state, materialize(doc))
    except:
        # A later peer change can depend on the structure being undone.
        if forward:
            undo(doc)
        else:
            redo(doc)
        state.status = "Kept this change because the equation depends on it."
        return False
    return True


def merge(mut a: Doc, mut b: Doc, concurrent: Bool = True) raises -> MathDocument:
    if not concurrent:
        # Only one writer has changed the previously synchronized tree.
        reconcile(a, b)
        return materialize(a)
    # Check the combined graph before publishing it to either editor. Two
    # individually valid moves can otherwise create a cycle or a ragged matrix.
    var preview = Doc(PREVIEW, TREE, MAP)
    preview.apply_update(a.encode_update())
    preview.apply_update(b.encode_update())
    var result = materialize(preview)
    reconcile(a, b)
    return result^
