"""Headless replay of switching ordinary topic inputs during semantic editing."""
from moxi import Event, Point
from moxi.event import *
from moxi_mindmap.application import MindMapApp, MapMode
from moxi_mindmap.model import MindMapDocument
from moxi_mindmap.commands import MapCommand
from moxi_mindmap.codec import encode, decode
from moxi_mindmap.topic_control import EditorField


def key(mut map: MindMapApp, code: Int, modifiers: Int = 0) raises:
    var event = Event()
    event.kind = KEY_DOWN_KIND
    event.key = code
    event.modifiers = modifiers
    _ = map.dispatch(event)


def type_text(mut map: MindMapApp, text: String) raises:
    var event = Event()
    event.kind = TEXT_INPUT_KIND
    event.text = text
    _ = map.dispatch(event)


def click_input(mut map: MindMapApp, id: Int) raises:
    var control = map.app.component.control_id(id, 1)
    for node in map.app.view.children:
        if node.id == control:
            var event = Event()
            event.kind = POINTER_DOWN_KIND
            event.position = Point(node.bounds.x + node.bounds.width / 2, node.bounds.y + node.bounds.height / 2)
            event.pointer_id = 7
            if map.app.component.control_at(event.position, map.app.view) != control:
                raise Error("Replay did not hit the requested ordinary input")
            _ = map.dispatch(event)
            event.kind = POINTER_UP_KIND
            _ = map.dispatch(event)
            return
    raise Error("Requested ordinary input was not published")


def labels(map: MindMapApp) -> String:
    return String(map.doc.topics[map.doc.at(2)].text, " / ", map.doc.topics[map.doc.at(3)].text)


def check_controls(doc: MindMapDocument) raises:
    var map = MindMapApp(doc)
    map.select(2)
    key(map, KEY_F2)
    type_text(map, "-draft")
    click_input(map, 2)
    if map.history.cursor != 0 or map.edit_id != 2 or map.editor_text(map.app.component.mount_index(2)) != "A-draft":
        raise Error("Same-owner click split or reset the current transaction")
    click_input(map, 3)
    type_text(map, "-cancelled")
    key(map, KEY_ESCAPE)
    if labels(map) != "A-draft / B" or map.history.cursor != 1:
        raise Error("Cancelling B must retain the prior committed A edit")
    type_text(map, "B-after-cancel")
    key(map, KEY_ENTER)
    if labels(map) != "A-draft / B-after-cancel" or map.history.cursor != 2:
        raise Error("Follow-up typing after cancel must still belong to B")
    map = MindMapApp(doc)
    map.select(2)
    map.begin_edit(EditorField.NOTE)
    type_text(map, "A note")
    click_input(map, 3)
    if map.doc.topics[map.doc.at(2)].note != "A note" or map.edit_field != EditorField.LABEL or map.edit_id != 3:
        raise Error("Switching a metadata editor must commit its field and begin B's label")
    type_text(map, "-draft")
    key(map, KEY_ENTER)
    if labels(map) != "A / B-draft" or map.doc.topics[map.doc.at(2)].note != "A note":
        raise Error("Metadata switch mixed topic fields")
    map = MindMapApp(doc)
    map.select(2)
    map.execute(MapCommand.CHILD)
    var created = map.edit_id
    type_text(map, "Created")
    click_input(map, 3)
    type_text(map, "-draft")
    key(map, KEY_ENTER)
    if len(map.doc.topics) != 4 or map.doc.topics[map.doc.at(created)].text != "Created" or labels(map) != "A / B-draft" or map.history.cursor != 2:
        raise Error("Switching a provisional creation lost its content or history")
    map.execute(MapCommand.UNDO)
    map.execute(MapCommand.UNDO)
    if len(map.doc.topics) != 3 or labels(map) != "A / B":
        raise Error("Provisional switch did not undo in separate steps")
    print("PASS same-owner, cancel/follow-up, metadata and provisional creation controls")


def check_save(doc: MindMapDocument, field: EditorField, tab_out: Bool, save_as: Bool) raises:
    var map = MindMapApp(doc)
    map.select(2)
    map.begin_edit(field)
    type_text(map, "-draft")
    if tab_out:
        key(map, KEY_TAB, MOD_SHIFT)
    key(map, 115, MOD_COMMAND | MOD_SHIFT if save_as else MOD_COMMAND)
    var expected = MapCommand.SAVE_AS if save_as else MapCommand.SAVE
    if map.pending != expected or map.mode != MapMode.IDLE or map.history.cursor != 1:
        raise Error("Save shortcut failed to publish the active field before requesting storage")
    var reopened = decode(encode(map.doc))
    var topic = reopened.topics[reopened.at(2)]
    if (topic.text != "A-draft" if field == EditorField.LABEL else topic.note != "-draft"):
        raise Error("Save request contains the old field value")
    key(map, KEY_DOWN)
    if map.pending != expected:
        raise Error("Navigation displaced Save before the host drained it")
    map.pending = MapCommand.NONE
    map.execute(MapCommand.UNDO)
    if encode(map.doc) != encode(doc):
        raise Error("Editing then saving should make one undo step")


def check_save_guards(doc: MindMapDocument, retry: Bool) raises:
    var map = MindMapApp(doc)
    map.select(2)
    map.begin_edit()
    var index = map.app.component.mount_index(2)
    map.app.component.mounts[index].child.input.set_composition("候", 0, 1)
    key(map, 115, MOD_COMMAND)
    if map.mode != MapMode.EDIT or map.pending != MapCommand.NONE or not map.app.component.mounts[index].child.input.has_composition():
        raise Error("Save must not commit or discard marked text")
    map.app.component.mounts[index].child.input.clear_composition()
    map.app.component.mounts[index].child.input.text = "invalid\x00draft"
    key(map, 115, MOD_COMMAND)
    if map.mode != MapMode.EDIT or map.pending != MapCommand.NONE or map.editor_text(index) != "invalid\x00draft" or map.history.cursor != 0:
        raise Error("A rejected Save must keep the draft available for correction")
    if retry:
        map.app.component.mounts[index].child.input.text = "Corrected"
        key(map, 115, MOD_COMMAND)
        if map.pending != MapCommand.SAVE or labels(map) != "Corrected / B" or map.history.cursor != 1:
            raise Error("Correcting the draft must allow one successful Save")
        return
    key(map, KEY_ESCAPE)
    if labels(map) != "A / B" or map.history.cursor != 0:
        raise Error("A rejected draft must still cancel cleanly")


def main() raises:
    var doc = MindMapDocument("Root")
    _ = doc.create(doc.root, 0, "A")
    _ = doc.create(doc.root, 1, "B")
    for field in List[EditorField]([EditorField.LABEL, EditorField.NOTE]):
        for tab_out in List[Bool]([True, False]):
            for save_as in List[Bool]([True, False]):
                check_save(doc, field, tab_out, save_as)
    check_save_guards(doc, True)
    check_save_guards(doc, False)
    var map = MindMapApp(doc)
    map.select(2)
    key(map, KEY_F2)
    type_text(map, "-draft")
    click_input(map, 3)
    print("after-switch semantic-owner=", map.edit_id, " canvas-owner=", map.app.component.editor, " focus=", map.focus(), " history=", map.history.cursor)
    var switched = map.mode == MapMode.EDIT and map.edit_id == 3 and map.app.component.editor == 3 and map.app.runtime.focus_id() == map.app.component.control_id(3, 1)
    type_text(map, "-draft")
    print("before-enter mounts=", map.editor_text(map.app.component.mount_index(2)), " / ", map.editor_text(map.app.component.mount_index(3)))
    key(map, KEY_ENTER)
    print("after-enter labels=", labels(map), " history=", map.history.cursor, " focus=", map.focus())
    if labels(map) != "A-draft / B-draft" or map.mode != MapMode.IDLE:
        raise Error("Switching topic inputs lost a draft")
    if not switched:
        raise Error("Switching topic inputs did not transfer semantic and canvas ownership together")
    if map.history.cursor != 2 or map.focus() != 3:
        raise Error("Switched edits must retain separate semantic history and final focus")
    var reopened = decode(encode(map.doc))
    if reopened.topics[reopened.at(2)].text != "A-draft" or reopened.topics[reopened.at(3)].text != "B-draft":
        raise Error("Committed drafts did not survive document serialization")
    # Ordinary follow-up typing on the focused topic must start another edit.
    type_text(map, "B-follow-up")
    key(map, KEY_ENTER)
    if labels(map) != "A-draft / B-follow-up" or map.history.cursor != 3:
        raise Error("Follow-up typing did not commit to the switched topic")
    map.execute(MapCommand.UNDO)
    if labels(map) != "A-draft / B-draft":
        raise Error("Undo did not restore the switched B edit")
    map.execute(MapCommand.UNDO)
    if labels(map) != "A-draft / B":
        raise Error("Undo must keep A when reversing B")
    map.execute(MapCommand.UNDO)
    if labels(map) != "A / B":
        raise Error("Undo must reverse A separately")
    for _ in range(3):
        map.execute(MapCommand.REDO)
    if labels(map) != "A-draft / B-follow-up":
        raise Error("Redo did not restore all follow-up history")
    print("PASS switched drafts, serialization, follow-up editing and three-step undo/redo")
    check_controls(doc)
