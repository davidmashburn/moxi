"""Ordinary fold controls commit drafts without opening or hiding an editor."""
from std.sys import argv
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


def click_control(mut map: MindMapApp, id: Int, suffix: Int = 1, direct: Bool = False) raises:
    var control = map.app.component.control_id(id, suffix)
    for node in map.app.view.children:
        if node.id == control:
            var event = Event()
            event.kind = CLICK_KIND if direct else POINTER_DOWN_KIND
            event.position = Point(node.bounds.x + node.bounds.width / 2, node.bounds.y + node.bounds.height / 2)
            event.pointer_id = 7
            if map.app.component.control_at(event.position, map.app.view) != control:
                raise Error("Replay did not hit the requested ordinary input")
            _ = map.dispatch(event)
            if direct:
                return
            event.kind = POINTER_UP_KIND
            _ = map.dispatch(event)
            return
    raise Error("Requested ordinary input was not published")




def require(value: Bool, message: String) raises:
    if not value:
        raise Error(message)


def check_title(map: MindMapApp, id: Int, text: String, visible: Bool) raises:
    if map.doc.topics[map.doc.at(id)].text != text:
        print("Expected", text, "received", map.doc.topics[map.doc.at(id)].text)
    require(map.doc.topics[map.doc.at(id)].text == text, "Wrong semantic label")
    require(map.editor_text(map.app.component.mount_index(id)) == text, "Stale mounted label")
    var object = map.app.component.document.objects[map.app.component.document.object_index[id]]
    require(object.title == String("#", id, " · ", text), "Stale projected title")
    require(object.hidden != visible, "Incorrect topic visibility")
    var published = False
    for node in map.app.view.children:
        if node.id == map.app.component.control_id(id, 1):
            published = True
            require(node.text == text, "Stale visible ordinary input")
    require(published == visible, "Incorrect ordinary input publication")


def check_fold(map: MindMapApp, folded: Bool, count: Int) raises:
    print("fold-check folded=", folded, " cursor=", count, " focus=", map.focus(), " mode=", map.mode.value)
    require(map.doc.topics[map.doc.at(2)].folded == folded, "Ancestor fold button did not toggle branch")
    require(map.mode == MapMode.IDLE, "Fold button opened a label editor")
    require(map.history.cursor == count, "Fold changed semantic history")
    require(map.focus() == 2 and 2 in map.layout.boxes, "Fold left hidden focus")


def check_remembered_child() raises:
    var doc = MindMapDocument("Root")
    var branch = doc.create(doc.root, 0, "Branch")
    var first = doc.create(branch, 0, "First")
    var last = doc.create(branch, 1, "Last")
    var other = doc.create(doc.root, 1, "Other")
    var map = MindMapApp(doc)
    map.select(last)
    map.execute(MapCommand.LEFT)
    map.execute(MapCommand.RIGHT)
    require(map.focus() == last, "Lost the remembered second child")
    map.begin_move()
    map.close_search()
    map.propose(other, 0)
    map.finish_move()
    require(map.doc.topics[map.doc.at(last)].parent == other, "Move did not commit")
    map.select(other)
    map.execute(MapCommand.FOLD)
    require(last not in map.layout.boxes, "Moved child should be hidden")
    map.select(branch)
    map.execute(MapCommand.SELECT_RIGHT)
    require(map.focus() == first and branch in map.app.component.state.selected,
            "Extended navigation selected a former child")
    map.execute(MapCommand.UNDO)
    map.select(branch)
    map.execute(MapCommand.RIGHT)
    require(map.focus() == last, "Undo lost remembered navigation")
    map.execute(MapCommand.REDO)
    map.select(branch)
    map.execute(MapCommand.RIGHT)
    require(map.focus() == first, "Redo followed the moved child")
    map.execute(MapCommand.DELETE)
    require(map.doc.contains(last) and not map.doc.contains(first),
            "Delete affected another branch")

    var deleted = MindMapApp(doc)
    deleted.select(last)
    deleted.execute(MapCommand.LEFT)
    deleted.execute(MapCommand.RIGHT)
    deleted.execute(MapCommand.DELETE)
    deleted.select(branch)
    deleted.execute(MapCommand.RIGHT)
    require(deleted.focus() == first, "Deleted child blocked navigation")


def main() raises:
    check_remembered_child()
    var doc = MindMapDocument("Root")
    _ = doc.create(1, 0, "Branch")
    _ = doc.create(2, 0, "Descendant")
    _ = doc.create(1, 1, "Peer")
    var map = MindMapApp(doc)
    map.select(3)
    key(map, KEY_F2)
    type_text(map, "-edited")
    click_control(map, 2, 2)
    check_fold(map, True, 1)
    check_title(map, 3, "Descendant-edited", False)
    check_title(map, 2, "Branch", True)
    map.execute(MapCommand.UNDO)
    check_fold(map, True, 0)
    check_title(map, 3, "Descendant", False)
    map.execute(MapCommand.REDO)
    check_fold(map, True, 1)
    check_title(map, 3, "Descendant-edited", False)
    click_control(map, 2, 2)
    check_fold(map, False, 1)
    check_title(map, 3, "Descendant-edited", True)
    click_control(map, 3)
    type_text(map, "-more")
    key(map, KEY_ENTER)
    check_title(map, 3, "Descendant-edited-more", True)
    click_control(map, 2, 2)
    check_fold(map, True, 2)
    map.execute(MapCommand.UNDO)
    check_fold(map, True, 1)
    check_title(map, 3, "Descendant-edited", False)
    map.execute(MapCommand.REDO)
    check_fold(map, True, 2)
    check_title(map, 3, "Descendant-edited-more", False)
    var saved = encode(map.doc)
    if len(argv()) == 2:
        with open(argv()[1], "w") as destination:
            destination.write(saved)
        with open(argv()[1], "r") as source:
            saved = source.read()
    var reopened = MindMapApp(decode(saved))
    reopened.select(2)
    check_fold(reopened, True, 0)
    check_title(reopened, 3, "Descendant-edited-more", False)
    click_control(reopened, 2, 2)
    check_fold(reopened, False, 0)
    reopened.select(3)
    check_title(reopened, 3, "Descendant-edited-more", True)
    reopened.select(4)
    check_title(reopened, 4, "Peer", True)
    print("PASS edited descendant, collapse/reopen, folded Undo/Redo, save/reopen and visible titles")
    # Same-owner fold controls must finish, rather than resize, their own editor.
    var same = MindMapApp(doc)
    same.select(2)
    key(same, KEY_F2)
    type_text(same, "-edited")
    click_control(same, 2, 2)
    check_fold(same, True, 1)
    check_title(same, 2, "Branch-edited", True)
    same.execute(MapCommand.UNDO)
    check_title(same, 2, "Branch", True)
    check_fold(same, True, 0)
    click_control(same, 2, 2)
    check_fold(same, False, 0)
    print("PASS same-owner edit/fold and idle fold controls")

    var switched = MindMapApp(doc)
    switched.select(2)
    key(switched, KEY_F2)
    type_text(switched, "-first")
    click_control(switched, 3, 1, True)
    require(switched.edit_id == 3, "Direct click did not transfer the edit")
    type_text(switched, "-next")
    key(switched, KEY_ENTER)
    check_title(switched, 2, "Branch-first", True)
    check_title(switched, 3, "Descendant-next", True)
    require(switched.history.cursor == 2, "Direct click merged draft histories")

    for trial in range(6):
        var owner = 2 + trial // 3
        var terminal = trial % 3
        var cancelled = MindMapApp(doc)
        cancelled.select(owner)
        key(cancelled, KEY_F2)
        type_text(cancelled, "-before")
        var button = cancelled.app.component.control_id(2, 2)
        var found = False
        for node in cancelled.app.view.children:
            if node.id == button:
                var event = Event()
                event.kind = POINTER_DOWN_KIND
                event.position = Point(node.bounds.x + node.bounds.width / 2, node.bounds.y + node.bounds.height / 2)
                event.pointer_id = 7
                _ = cancelled.dispatch(event)
                if terminal == 1:
                    event.position.x = node.bounds.x + node.bounds.width + 40
                    require(cancelled.app.component.control_at(event.position, cancelled.app.view) != button, "Release still inside fold button")
                    event.kind = DRAG_BEGIN_KIND
                    _ = cancelled.dispatch(event)
                    event.kind = DRAG_UPDATE_KIND
                    _ = cancelled.dispatch(event)
                    event.kind = DROP_KIND
                elif terminal == 2:
                    event.position.x = node.bounds.x + node.bounds.width + 40
                    require(cancelled.app.component.control_at(event.position, cancelled.app.view) != button, "Release still inside fold button")
                    event.kind = POINTER_UP_KIND
                else:
                    event.kind = POINTER_CANCEL_KIND
                _ = cancelled.dispatch(event)
                found = True
                break
        require(found, "Cancel control did not find fold button")
        type_text(cancelled, "-after")
        key(cancelled, KEY_ENTER)
        if owner == 3:
            check_title(cancelled, 3, "Descendant-before-after", True)
            check_title(cancelled, 2, "Branch", True)
        else:
            check_title(cancelled, 2, "Branch-before-after", True)
            check_title(cancelled, 3, "Descendant", True)
        require(not cancelled.doc.topics[cancelled.doc.at(2)].folded, "Cancelled press folded branch")
        require(cancelled.history.cursor == 1, "Cancelled press split edit history")
        print("PASS cancelled fold press retains draft ownership")
