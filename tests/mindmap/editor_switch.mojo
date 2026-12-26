"""Headless replay of switching ordinary topic inputs during semantic editing."""
from moxi import Event, Point
from moxi.event import *
from moxi_mindmap.application import MindMapApp, MapMode
from moxi_mindmap.model import MindMapDocument
from moxi_mindmap.commands import MapCommand
from moxi_mindmap.codec import encode, decode
from moxi_mindmap.topic_control import EditorField


def key(mut map: MindMapApp, code: Int) raises:
    var event = Event()
    event.kind = KEY_DOWN_KIND
    event.key = code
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


def main() raises:
    var doc = MindMapDocument("Root")
    _ = doc.create(doc.root, 0, "A")
    _ = doc.create(doc.root, 1, "B")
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
