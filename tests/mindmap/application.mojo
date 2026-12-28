from std.collections import Dict
from moxi_mindmap.model import *
from moxi_mindmap.application import MindMapApp, MapMode
from moxi_mindmap.commands import MapCommand
from moxi_mindmap.codec import encode
from moxi import Event, Point, Rect
from moxi.scene import SCENE_TEXT, SCENE_LINE
from moxi_canvas import CanvasCommand
from moxi_canvas.native import clip_scene
from moxi_mindmap.fixtures import useful_map, large_map
from moxi_mindmap.layout import MapLayout
from moxi_canvas.geometry import overlaps
from moxi.event import *

def check_recovery_labels() raises:
    # Recreate the two sloping routes in the D04 save/recovery view.
    var doc = useful_map()
    doc.topics[doc.at(2)].folded = True
    doc.topics[doc.at(4)].side = Side.LEFT
    doc.topics[doc.at(4)].spacing = 20
    doc.topics[doc.at(4)].text += " · 한국어 עברית 🙂 · recovered draft"
    doc.connect(2, 6)
    var map = MindMapApp(doc)
    map.select(2)
    var subtitles = Dict[Int, String]()
    for node in map.app.view.children:
        subtitles[node.id] = node.text
    if "▸ 1 child · 1 link ·" not in subtitles[map.app.component.control_id(2, 2)]:
        raise Error("Folded topic must use singular counts")
    if "0 children · 2 links" not in subtitles[map.app.component.control_id(6, 2)]:
        raise Error("Count incoming links and retain plural forms")
    for zoom in [0.5, 1.0, 2.0]:
        map.app.component.state.camera.zoom_at(zoom, Point(600, 410))
        map.app.rebuild_localized()
        var scene = clip_scene(map.app.component.edge_scene(), map.app.root_bounds)
        var found = False
        for command in scene.commands:
            if command.kind == SCENE_TEXT and command.text == "Related":
                found = True
                # 11-point AppKit label ink plus a small margin, in screen points.
                var ink = Rect(command.bounds.x - 1, command.bounds.y, 44, 14)
                for line in clip_scene(scene, ink).commands:
                    if line.kind == SCENE_LINE:
                        raise Error("Connector crosses Related")
                for card in map.app.component.publication.bounds:
                    if overlaps(ink, card):
                        raise Error("Topic obscures Related")
        if not found:
            raise Error("Missing crosslink label")

def check_duplicate_branch() raises:
    var doc = MindMapDocument("Root")
    var a = doc.create(doc.root, 0, "A")
    var child = doc.create(a, 0, "B")
    var map = MindMapApp(doc)
    map.select(a)
    map.select(child, True)
    if map.focus() != child or len(map.selected()) != 2:
        raise Error("Expected a branch and its focused child")
    map.execute(MapCommand.DUPLICATE)
    var siblings = map.doc.children(doc.root)
    if len(siblings) != 2 or len(map.doc.children(a)) != 1:
        raise Error("Duplicate must create a sibling of the selected branch")
    var copied = siblings[1]
    var children = map.doc.children(copied)
    if copied == a or len(children) != 1 or children[0] == child or map.doc.topics[map.doc.at(children[0])].text != "B":
        raise Error("Duplicate must copy the child once with a new identity")
    var duplicated = encode(map.doc)
    # History keeps allocated IDs reserved after Undo.
    doc.next_id = map.doc.next_id
    map.execute(MapCommand.UNDO)
    if encode(map.doc) != encode(doc):
        raise Error("One Undo must remove the entire duplicate")
    map.execute(MapCommand.REDO)
    if encode(map.doc) != duplicated:
        raise Error("Redo must restore the same duplicate")

def check_visible_navigation() raises:
    var doc = MindMapDocument("Root")
    var first = doc.create(doc.root, 0, "Keep A")
    var hidden = doc.create(doc.root, 1, "Other")
    var last = doc.create(doc.root, 2, "Keep B")
    var child = doc.create(hidden, 0, "Child")
    doc.connect(hidden, child)
    var map = MindMapApp(doc)
    map.filter = "Keep"
    map.sync()
    map.select(first)
    map.execute(MapCommand.DOWN)
    if map.focus() != last:
        raise Error("Down must skip a filtered sibling")
    map.execute(MapCommand.UP)
    map.execute(MapCommand.SELECT_DOWN)
    if map.focus() != last or len(map.selected()) != 2 or hidden in map.selected():
        raise Error("A keyboard range must contain only visible topics")
    map.execute(MapCommand.DELETE)
    if map.doc.contains(first) or map.doc.contains(last) or not map.doc.contains(child) or len(map.doc.links) != 1:
        raise Error("Deleting the range must preserve the hidden branch and link")
    map.execute(MapCommand.UNDO)
    if encode(map.doc) != encode(doc):
        raise Error("One Undo must restore the visible range")
    map.filter = "Keep B"
    map.sync()
    map.select(doc.root)
    map.execute(MapCommand.RIGHT)
    if map.focus() != last:
        raise Error("Root navigation must skip filtered children")

    map.filter = ""
    var other = map.doc.create(hidden, 1, "Second")
    map.partial[hidden] = 1
    map.last_children[hidden] = other
    map.sync()
    map.select(hidden)
    map.execute(MapCommand.RIGHT)
    map.execute(MapCommand.DOWN)
    if map.focus() != child:
        raise Error("Remembered children and siblings must be visible")
    _ = map.partial.pop(hidden)
    map.sync()
    map.select(hidden)
    map.execute(MapCommand.RIGHT)
    if map.focus() != other:
        raise Error("Temporarily hidden children must retain their preference")

def check_move_owner() raises:
    for keyboard in [False, True]:
        var map = MindMapApp(useful_map())
        map.select(5)
        var event = Event()
        event.pointer_id = 9
        if keyboard:
            map.begin_move()
            event.kind = TEXT_INPUT_KIND
            event.text = "Research"
            _ = map.dispatch(event)
            event.kind = KEY_DOWN_KIND
            event.key = KEY_ENTER
            _ = map.dispatch(event)
        else:
            var source = map.app.component.state.camera.rect(map.app.component.document.world_bounds(5))
            event.kind = POINTER_DOWN_KIND
            event.position = Point(source.x + 25, source.y + 5)
            event.buttons = 1
            _ = map.dispatch(event)
            var parent = map.app.component.state.camera.rect(map.app.component.document.world_bounds(2))
            event.kind = POINTER_MOVE_KIND
            event.position = Point(parent.x + parent.width / 2, parent.y + parent.height / 2)
            _ = map.dispatch(event)
        if map.mode != MapMode.MOVE or map.destination != 2:
            raise Error("Move needs a valid starting preview")
        var target = map.app.component.toolbar_target(CanvasCommand(MapCommand.MOVE.value))
        var click = Event()
        click.kind = CLICK_KIND
        click.pointer_id = 24
        click.target = target
        for node in map.app.view.children:
            if node.id == target:
                click.position = Point(node.bounds.x + node.bounds.width / 2, node.bounds.y + node.bounds.height / 2)
        _ = map.dispatch(click)
        if map.mode != MapMode.MOVE or map.destination != 2 or map.choosing:
            raise Error("A direct toolbar click replaced the active move")
        var other = map.app.component.state.camera.rect(map.app.component.document.world_bounds(6))
        var foreign = Event()
        foreign.pointer_id = 24
        foreign.position = Point(other.x + other.width / 2, other.y + other.height / 2)
        for kind in [POINTER_MOVE_KIND, POINTER_DOWN_KIND, DRAG_BEGIN_KIND, DRAG_UPDATE_KIND, DROP_KIND, POINTER_UP_KIND, POINTER_CANCEL_KIND]:
            foreign.kind = kind
            _ = map.dispatch(foreign)
            if map.mode != MapMode.MOVE or map.destination != 2 or map.history.generation != 0:
                raise Error("Unrelated pointer changed a branch move")
        if keyboard:
            event.kind = KEY_DOWN_KIND
            event.key = KEY_ENTER
        else:
            event.kind = POINTER_UP_KIND
            event.buttons = 0
        _ = map.dispatch(event)
        if map.mode != MapMode.IDLE or map.doc.topics[map.doc.at(5)].parent != 2 or map.history.generation != 1:
            raise Error("The original input must commit exactly its chosen destination")
        map.execute(MapCommand.UNDO)
        if map.doc.topics[map.doc.at(5)].parent != 4:
            raise Error("Undo must restore the original branch")


def check_autopan_release(terminal: Int, keep_slot: Bool) raises:
    var doc = MindMapDocument("Root")
    var source_id = doc.create(doc.root, 0, "Source")
    var target_id = doc.create(doc.root, 1, "Target")
    if keep_slot:
        _ = doc.create(target_id, 0, "Existing")
    var map = MindMapApp(doc)
    map.select(source_id)
    var before = encode(map.doc)
    var viewport = map.app.component.state.camera.viewport
    var target = map.app.component.state.camera.rect(
        map.app.component.document.world_bounds(target_id)
    )
    var hold = Point(viewport.x + viewport.width - 4,
                     target.y + target.height / 2)
    # Put the target's center in the right autopan strip using supported input.
    var event = Event()
    event.kind = SCROLL_KIND
    event.position = Point(viewport.x + viewport.width / 2,
                           viewport.y + viewport.height / 2)
    event.scroll_delta = Point(hold.x - target.x - target.width / 2, 0)
    _ = map.dispatch(event)
    target = map.app.component.state.camera.rect(
        map.app.component.document.world_bounds(target_id)
    )
    if not target.contains(hold):
        raise Error("Probe setup: idle scroll did not position the target")
    var source = map.app.component.state.camera.rect(
        map.app.component.document.world_bounds(source_id)
    )
    event = Event()
    event.kind = POINTER_DOWN_KIND
    event.position = Point(source.x + 25, source.y + 5)
    event.buttons = 1
    event.pointer_id = 9
    _ = map.dispatch(event)
    if map.mode != MapMode.MOVE:
        raise Error("Probe setup: public header press did not begin a move")
    event.kind = POINTER_MOVE_KIND
    event.position = hold
    _ = map.dispatch(event)
    if map.destination != target_id:
        raise Error("Probe setup: no initial semantic destination")
    var camera_x = map.app.component.state.camera.x
    var tick = Event()
    tick.kind = FRAME_TICK_KIND
    tick.delta_seconds = 0.05
    if keep_slot:
        if map.slot != 1:
            raise Error("Expected append slot on initial hover")
        var arrow = Event()
        arrow.kind = KEY_DOWN_KIND
        arrow.key = KEY_LEFT
        _ = map.dispatch(arrow)
        if map.slot != 0:
            raise Error("Left did not select the first slot")
        _ = map.dispatch(tick)
        if map.app.component.state.camera.x == camera_x or map.destination != target_id:
            raise Error("Expected autopan within the same drop region")
        event.kind = terminal
        event.buttons = 0
        _ = map.dispatch(event)
        var children = map.doc.children(target_id)
        if len(children) != 2 or children[0] != source_id or map.history.generation != 1:
            raise Error("Autopan within the same region lost the keyboard slot")
        return
    for _ in range(80):
        _ = map.dispatch(tick)
    if map.app.component.state.camera.x == camera_x:
        raise Error("Probe setup: public frame ticks did not autopan")
    for object in map.app.component.document.objects:
        if not object.hidden and map.app.component.state.camera.rect(object.bounds).contains(hold):
            raise Error("Probe setup: release point still has a semantic target")
    if encode(map.doc) != before or map.history.generation != 0:
        raise Error("Preview/autopan changed semantic content before release")
    if map.destination >= 0 or map.app.component.has_destination or map.hover >= 0:
        raise Error("Autopan retained a branch destination outside the pointer")
    event.kind = terminal
    event.buttons = 0
    _ = map.dispatch(event)
    if map.mode != MapMode.IDLE or encode(map.doc) != before or map.history.generation != 0:
        raise Error("Stationary release committed a parent that autopanned away")


def check_move_release() raises:
    for terminal in [POINTER_UP_KIND, DROP_KIND]:
        for release in range(5):
            var map = MindMapApp(useful_map())
            map.select(5)
            var event = Event()
            event.pointer_id = 9
            var camera = map.app.component.state.camera
            var source = camera.rect(map.app.component.document.world_bounds(5))
            event.kind = POINTER_DOWN_KIND
            event.position = Point(source.x + 25, source.y + 5)
            event.buttons = 1
            _ = map.dispatch(event)
            if map.mode != MapMode.MOVE:
                raise Error("Missing branch capture")
            if release != 2 and release != 4:
                var preview = camera.rect(map.app.component.document.world_bounds(6))
                event.kind = POINTER_MOVE_KIND
                event.position = Point(preview.x + preview.width / 2, preview.y + preview.height / 2)
                _ = map.dispatch(event)
                if map.destination != 6:
                    raise Error("Missing initial branch preview")
            event.kind = terminal
            event.buttons = 0
            if release == 0 or release == 2:
                var parent = camera.rect(map.app.component.document.world_bounds(2))
                event.position = Point(parent.x + parent.width / 2, parent.y + parent.height / 2)
            elif release == 1:
                event.position = Point(-40, -40)
            elif release == 3:
                event.position = Point(source.x + source.width / 2, source.y + source.height / 2)
            _ = map.dispatch(event)
            var changed = release == 0 or release == 2
            if map.mode != MapMode.IDLE or map.history.generation != Int(changed):
                raise Error("Release must end the session and only commit valid moves")
            if map.doc.topics[map.doc.at(5)].parent != (2 if changed else 4):
                raise Error("Branch move ignored the release position")
            if changed:
                map.execute(MapCommand.UNDO)
                if map.doc.topics[map.doc.at(5)].parent != 4:
                    raise Error("Release must commit one reversible branch move")


def check_spacing_release() raises:
    for key in [KEY_LEFT, KEY_RIGHT]:
        for delta in [60, 95]:
            for terminal in [POINTER_UP_KIND, DROP_KIND]:
                var map = MindMapApp(useful_map())
                map.select(5)
                var prior = map.doc
                var camera = map.app.component.state.camera
                var source = camera.rect(map.app.component.document.world_bounds(5))
                var start = Point(source.x + source.width - 3, source.y + source.height - 3)
                var event = Event()
                event.kind = POINTER_DOWN_KIND
                event.position = start
                event.buttons = 1
                _ = map.dispatch(event)
                if map.mode != MapMode.SPACING:
                    raise Error("Expected a spacing capture")
                event.kind = POINTER_MOVE_KIND
                event.position.x += 60
                _ = map.dispatch(event)
                var press = Event()
                press.kind = KEY_DOWN_KIND
                press.key = key
                _ = map.dispatch(press)
                event.kind = terminal
                event.buttons = 0
                event.position.x = start.x + Float32(delta)
                _ = map.dispatch(event)
                var expected = prior
                expected.topics[expected.at(5)].spacing += Int(Float32(delta) / Float32(camera.zoom))
                if encode(map.doc) != encode(expected) or map.history.generation != 1:
                    raise Error("Sibling navigation changed the spacing edit")
                map.execute(MapCommand.UNDO)
                if encode(map.doc) != encode(prior):
                    raise Error("Spacing edit failed to undo in one step")


def check_history_focus(redo: Bool, folded: Bool) raises:
    var doc = MindMapDocument("Root")
    doc.arrangement = Arrangement.RIGHT_ONLY
    var branch = doc.create(doc.root, 0, "Branch")
    _ = doc.create(branch, 0, "Kept child")
    var child = doc.create(doc.root if redo else branch, 1, "Moved child")
    var map = MindMapApp(doc)
    map.select(child)
    if redo:
        map.execute(MapCommand.LEVEL_RIGHT)
        map.execute(MapCommand.UNDO)
    else:
        map.execute(MapCommand.LEVEL_LEFT)
    if map.doc.topics[map.doc.at(child)].parent != doc.root:
        raise Error("Expected a visible sibling before restoring history")
    if folded:
        map.select(branch)
        map.execute(MapCommand.FOLD)
    map.select(child)
    map.execute(MapCommand.REDO if redo else MapCommand.UNDO)
    if map.doc.topics[map.doc.at(child)].parent != branch or map.doc.topics[map.doc.at(branch)].folded != folded:
        raise Error("History must restore ancestry and preserve fold preferences")
    var expected = branch if folded else child
    if map.focus() != expected or map.anchor != expected or expected not in map.layout.boxes:
        raise Error("History must focus the nearest visible ancestor of a hidden topic")
    var selected = map.selected()
    if len(selected) != 1 or selected[0] != expected:
        raise Error("Selection did not follow restored focus")
    var event = Event()
    event.kind = KEY_DOWN_KIND
    event.key = KEY_F2
    _ = map.handle(event)
    if map.mode != MapMode.EDIT or map.edit_id != expected:
        raise Error("F2 must edit the visible topic after history restoration")
    map.cancel()


def check_search_editor(filtering: Bool) raises:
    var doc = MindMapDocument("Root")
    var branch = doc.create(doc.root, 0, "Branch")
    var needle = doc.create(branch, 0, "Needle")
    var child = doc.create(needle, 0, "Child")
    doc.topics[doc.at(branch)].folded = True
    var map = MindMapApp(doc)
    map.execute(MapCommand.FILTER if filtering else MapCommand.FIND)
    var event = Event()
    event.kind = TEXT_INPUT_KIND
    # Filtering matches the breadcrumb even when the topic label differs.
    event.text = "Root" if filtering else "Needle"
    _ = map.dispatch(event)
    event.kind = KEY_DOWN_KIND
    event.key = KEY_DOWN
    for _ in range(len(map.results)):
        if map.results[map.result_index] == needle:
            break
        _ = map.dispatch(event)
    event.key = KEY_ENTER
    _ = map.dispatch(event)
    if map.focus() != needle or needle not in map.layout.boxes:
        raise Error("The chosen search result must be visible")
    event.key = KEY_SPACE
    _ = map.dispatch(event)
    if needle not in map.layout.boxes or child in map.layout.boxes or not map.doc.topics[map.doc.at(branch)].folded:
        raise Error("Folding must keep the search path visible and hide the selected topic's children")
    event.key = KEY_F2
    _ = map.dispatch(event)
    event.kind = TEXT_INPUT_KIND
    event.text = "-edited"
    _ = map.dispatch(event)
    event.kind = KEY_DOWN_KIND
    event.key = KEY_ENTER
    _ = map.dispatch(event)
    if map.doc.topics[map.doc.at(needle)].text != "Needle-edited":
        raise Error("Search target did not receive the edit")
    if filtering:
        for cancel in [True, False]:
            map.select(needle)
            var created = map.doc.next_id
            event.key = KEY_TAB
            _ = map.dispatch(event)
            if map.mode != MapMode.EDIT or map.edit_id != created or created not in map.layout.boxes:
                raise Error("Filtered insertion must open a visible editor")
            event.kind = TEXT_INPUT_KIND
            event.text = "Draft"
            _ = map.dispatch(event)
            event.kind = KEY_DOWN_KIND
            event.key = KEY_ESCAPE if cancel else KEY_ENTER
            _ = map.dispatch(event)
            if cancel:
                if map.doc.contains(created) or needle not in map.layout.boxes or map.focus() != needle:
                    raise Error("Cancel must restore the previous search path")
            elif created not in map.layout.boxes or map.doc.topics[map.doc.at(created)].text != "Draft":
                raise Error("Committed insertion must remain visible until the filter is cleared")
    event.key = KEY_ESCAPE
    _ = map.dispatch(event)
    if needle in map.layout.boxes or map.filter != "" or not map.doc.topics[map.doc.at(branch)].folded:
        raise Error("Escape must remove the temporary path without changing the ancestor fold")


def check_insertion_cancel() raises:
    var doc = MindMapDocument("Root")
    var source = doc.create(doc.root, 0, "Branch")
    for command in [MapCommand.CHILD, MapCommand.SIBLING, MapCommand.PREVIOUS, MapCommand.PARENT]:
        var map = MindMapApp(doc)
        map.select(source)
        var created = map.doc.next_id
        map.execute(command)
        if map.mode != MapMode.EDIT or map.edit_id != created:
            raise Error("Insertion must open a provisional editor")
        var event = Event()
        event.kind = KEY_DOWN_KIND
        event.key = KEY_ESCAPE
        _ = map.dispatch(event)
        if map.doc.contains(created) or map.history.generation != 0 or map.focus() != source or map.anchor != source:
            raise Error("Escape must return to the topic that launched insertion")
        event.kind = TEXT_INPUT_KIND
        event.text = "Followup"
        _ = map.dispatch(event)
        event.kind = KEY_DOWN_KIND
        event.key = KEY_ENTER
        _ = map.dispatch(event)
        if map.doc.topics[map.doc.at(source)].text != "Followup" or map.doc.topics[map.doc.at(doc.root)].text != "Root":
            raise Error("Typing after Escape must edit the original topic")


def check_find_next_after_reorder() raises:
    var doc = MindMapDocument("Root")
    var first = doc.create(doc.root, 0, "Match A")
    var middle = doc.create(doc.root, 1, "Match B")
    var last = doc.create(doc.root, 2, "Match C")
    var map = MindMapApp(doc)
    map.execute(MapCommand.FIND)
    var event = Event()
    event.kind = TEXT_INPUT_KIND
    event.text = "Match"
    _ = map.dispatch(event)
    event.kind = KEY_DOWN_KIND
    event.key = KEY_DOWN
    _ = map.dispatch(event)
    event.key = KEY_ENTER
    _ = map.dispatch(event)
    if map.focus() != middle:
        raise Error("Find must select the second match")
    map.execute(MapCommand.REORDER_DOWN)
    map.execute(MapCommand.FIND_NEXT)
    if map.focus() != first:
        raise Error("Find Next must wrap after moving the current match to the end")
    map.execute(MapCommand.FIND_NEXT)
    map.execute(MapCommand.FIND_NEXT)
    if map.focus() != middle:
        raise Error("Find Next must follow the reordered outline")
    map.execute(MapCommand.UNDO)
    if map.focus() != middle:
        raise Error("Undo must restore the moved topic")
    map.execute(MapCommand.FIND_NEXT)
    if map.focus() != last:
        raise Error("Find Next must advance from the restored topic")
    map.execute(MapCommand.DELETE)
    map.execute(MapCommand.FIND_NEXT)
    if map.focus() != first:
        raise Error("Find Next must wrap after deleting the last match")
    map.execute(MapCommand.ROOT)
    map.execute(MapCommand.FIND_NEXT)
    if map.focus() != middle:
        raise Error("Moving outside the results must preserve search progress")


def check_find_next_after_bulk_delete() raises:
    var doc = MindMapDocument("Root")
    var first = doc.create(doc.root, 0, "Match A")
    _ = doc.create(doc.root, 1, "Match B")
    var third = doc.create(doc.root, 2, "Match C")
    var last = doc.create(doc.root, 3, "Match D")
    var map = MindMapApp(doc)
    map.execute(MapCommand.FIND)
    var event = Event()
    event.kind = TEXT_INPUT_KIND
    event.text = "Match"
    _ = map.dispatch(event)
    event.kind = KEY_DOWN_KIND
    event.key = KEY_DOWN
    for _ in range(3):
        _ = map.dispatch(event)
    event.key = KEY_ENTER
    _ = map.dispatch(event)
    if map.focus() != last:
        raise Error("Find must select the last match")
    map.execute(MapCommand.UP)
    map.execute(MapCommand.SELECT_DOWN)
    map.execute(MapCommand.DELETE)
    if map.doc.contains(third) or map.doc.contains(last) or map.focus() != doc.root:
        raise Error("Deleting both tail matches must restore root focus")
    map.execute(MapCommand.FIND_NEXT)
    if map.focus() != first:
        raise Error("Find Next must wrap after deleting several tail matches")


def check_forest_side(left: Bool) raises:
    var doc = MindMapDocument("Root")
    var a = doc.create(doc.root, 0, "A")
    var b = doc.create(doc.root, 1, "B")
    var child = doc.create(a, 0, "Child")
    var old = Side.RIGHT if left else Side.LEFT
    var wanted = Side.LEFT if left else Side.RIGHT
    for id in [a, b, child]:
        doc.topics[doc.at(id)].side = old
    doc.connect(a, b, "A to B")
    var map = MindMapApp(doc)
    for cancel in [True, False]:
        map.select(b)
        map.select(child, True)
        map.select(a, True)
        map.begin_move(pointer=True)
        var root = map.app.component.state.camera.rect(
            map.app.component.document.world_bounds(doc.root)
        )
        var fraction = Float32(0.25) if left else Float32(0.75)
        map.preview_move(Point(root.x + root.width * fraction, root.y + root.height / 2))
        for id in [a, b]:
            if map.proposed.topics[map.proposed.at(id)].side != wanted:
                raise Error("Each selected branch must preview the root drop side")
        if map.proposed.topics[map.proposed.at(child)].side != old:
            raise Error("A selected descendant must move with its branch")
        if cancel:
            map.cancel()
            if map.history.cursor != 0 or encode(map.doc) != encode(doc):
                raise Error("Cancelled forest drop changed the document or history")
        else:
            map.finish_move()
    var expected = doc
    for id in [a, b]:
        expected.topics[expected.at(id)].side = wanted
    if map.history.cursor != 1 or encode(map.doc) != encode(expected):
        raise Error("A forest drop must preserve links, descendants and branch order")
    map.execute(MapCommand.UNDO)
    if encode(map.doc) != encode(doc):
        raise Error("Undo must restore both original sides")
    map.execute(MapCommand.REDO)
    if encode(map.doc) != encode(expected):
        raise Error("Redo must restore the entire forest drop")


def check_moving_sibling_edges() raises:
    var doc = MindMapDocument("Root")
    var parent = doc.create(doc.root, 0, "Parent")
    var a = doc.create(parent, 0, "A")
    var b = doc.create(parent, 1, "B")
    var c = doc.create(parent, 2, "C")
    for target in [a, b, c]:
        var map = MindMapApp(doc)
        map.select(a)
        map.select(b, True)
        map.begin_move(pointer=True, pointer_id=9)
        var r = map.app.component.state.camera.rect(map.app.component.document.world_bounds(target))
        var event = Event()
        event.pointer_id = 9
        event.kind = POINTER_MOVE_KIND
        event.position = Point(r.x + r.width / 2, r.y + r.height * 0.1)
        _ = map.dispatch(event)
        if map.slot != 0 or encode(map.proposed) != encode(doc):
            raise Error("Drop above the selected forest or its next sibling must preserve order")
        event.kind = POINTER_UP_KIND
        event.position.y = r.y + r.height * 0.9
        _ = map.dispatch(event)
        var changed = target == c
        var expected = doc
        if changed:
            expected.move([a, b], parent, 1)
        if map.mode != MapMode.IDLE or map.history.cursor != Int(changed) or encode(map.doc) != encode(expected):
            raise Error("Only dropping below the unselected sibling should move the forest")
        if changed:
            map.execute(MapCommand.UNDO)
            if encode(map.doc) != encode(doc):
                raise Error("Undo must restore the original sibling order")


def main() raises:
    check_moving_sibling_edges()
    check_forest_side(True)
    check_forest_side(False)
    check_find_next_after_bulk_delete()
    check_find_next_after_reorder()
    check_insertion_cancel()
    check_search_editor(False)
    check_search_editor(True)
    for redo in [False, True]:
        check_history_focus(redo, False)
        check_history_focus(redo, True)
    check_spacing_release()
    check_move_release()
    for terminal in [POINTER_UP_KIND, DROP_KIND]:
        check_autopan_release(terminal, True)
        check_autopan_release(terminal, False)
    check_move_owner()
    check_visible_navigation()
    check_duplicate_branch()
    check_recovery_labels()
    var map = MindMapApp(MindMapDocument("Root"))
    map.execute(MapCommand.CHILD)
    var event = Event()
    event.kind = TEXT_INPUT_KIND
    event.text = "日本語 · العربية · café"
    _ = map.dispatch(event)
    event.kind = KEY_DOWN_KIND
    event.key = KEY_ENTER
    _ = map.dispatch(event)
    if len(map.doc.topics) != 2 or map.doc.topics[1].text != "日本語 · العربية · café":
        raise Error("creation through shared canvas text controls")
    map.execute(MapCommand.SIBLING)
    map.finish_edit()
    map.select(2)
    var before = encode(map.doc)
    map.begin_move()
    map.close_search()
    map.propose(3, 0)
    if not map.app.component.has_destination:
        raise Error("Semantic geometry preview was rejected")
    map.cancel()
    if encode(map.doc) != before:
        raise Error("cancel changed document")
    map.begin_move()
    map.close_search()
    map.propose(3, 0)
    map.finish_move()
    if map.doc.topics[map.doc.at(2)].parent != 3:
        raise Error("reparent")
    map.execute(MapCommand.UNDO)
    if map.doc.topics[map.doc.at(2)].parent != 1:
        raise Error("one step undo")
    map = MindMapApp(useful_map())
    map.select(5)
    map.begin_move()
    map.close_search()
    map.propose(2, 1)
    if not map.app.component.has_destination:
        raise Error("Cross-side semantic edge/port preview rejected")
    var proposal = map.app.component.destination
    var proposed_layout = MapLayout()
    proposed_layout.compute(map.proposed)
    var final_branch = proposed_layout.boxes[5]
    var preview_branch = proposal.world_bounds(5)
    if preview_branch.x != final_branch.x or overlaps(preview_branch, proposal.world_bounds(3)):
        raise Error("Keyboard preview must show the destination lane without overlapping a stationary sibling")
    var shown_branch = map.app.component.state.camera.rect(preview_branch)
    if shown_branch.x < map.app.component.state.camera.viewport.x or shown_branch.y < map.app.component.state.camera.viewport.y:
        raise Error("Keyboard destination must be revealed inside the viewport")
    var revision = map.app.component.document.revision
    if map.app.component.propose_destination(proposal, "Not opted in", revision):
        raise Error("Geometry-only default accepted semantic graph change")
    var corrupt = proposal
    corrupt.ports[0].x = 2
    if map.app.component.propose_destination(corrupt, "Invalid anchor", revision, semantic_graph=True):
        raise Error("Semantic hook accepted invalid normalized anchor")
    corrupt = proposal
    corrupt.objects[0].title = "Unrelated content mutation"
    if map.app.component.propose_destination(corrupt, "Content change", revision, semantic_graph=True):
        raise Error("Semantic hook accepted unrelated content")
    corrupt = proposal
    corrupt.ports[0].object = 99999
    if map.app.component.propose_destination(corrupt, "Port ownership change", revision, semantic_graph=True):
        raise Error("Semantic hook accepted port ownership change")
    if map.app.component.propose_destination(proposal, "Stale revision", revision - 1, semantic_graph=True):
        raise Error("Semantic hook accepted stale revision")
    map.cancel()
    map.select(5)
    before = encode(map.doc)
    var generation = map.history.generation
    var source = map.app.component.state.camera.rect(map.app.component.document.world_bounds(5))
    var target = map.app.component.state.camera.rect(map.app.component.document.world_bounds(6))
    event = Event()
    event.kind = POINTER_DOWN_KIND
    event.position = Point(source.x + 25, source.y + 5)
    event.buttons = 1
    event.pointer_id = 9
    _ = map.dispatch(event)
    if map.mode != MapMode.MOVE:
        raise Error("Header pointer did not begin semantic branch move")
    event.kind = POINTER_MOVE_KIND
    event.position = Point(target.x + target.width / 2, target.y + target.height / 2)
    _ = map.dispatch(event)
    if map.destination != 6 or not map.app.component.has_destination or encode(map.doc) != before:
        raise Error("Pointer preview must be published without changing content")
    preview_branch = map.app.component.destination.world_bounds(5)
    var preview_parent = map.app.component.destination.world_bounds(6)
    if preview_branch.x < preview_parent.x + preview_parent.width:
        raise Error("Valid pointer destination must not hide the parent beneath the dragged card")
    event.kind = POINTER_CANCEL_KIND
    _ = map.dispatch(event)
    if encode(map.doc) != before or map.history.generation != generation:
        raise Error("Pointer cancel changed semantic history")
    map.select(4)
    map.begin_edit()
    var edit_before = encode(map.doc)
    var height_before = map.app.component.document.world_bounds(4).height
    var neighbor_mount = map.app.component.mount_index(6)
    var neighbor_builds = map.app.component.mounts[neighbor_mount].builds
    event = Event()
    event.kind = KEY_DOWN_KIND
    event.key = KEY_LEFT
    _ = map.dispatch(event)
    event.kind = TEXT_INPUT_KIND
    event.text = "!"
    _ = map.dispatch(event)
    if map.app.component.mounts[neighbor_mount].builds != neighbor_builds:
        raise Error("Caret and same-size text edits must not relayout neighboring controls")
    if "!" not in map.editor_text(map.app.component.mount_index(4)):
        raise Error("Same-size draft input was not dispatched")
    event = Event()
    event.kind = TEXT_INPUT_KIND
    event.text = " · 한국어 עברית 🙂\nAnother wrapped draft row"
    _ = map.dispatch(event)
    if map.app.component.document.world_bounds(4).height <= height_before or encode(map.doc) != edit_before:
        raise Error("Wrapped draft must grow its editor without committing semantic text")
    if overlaps(map.app.component.document.world_bounds(4), map.app.component.document.world_bounds(6)):
        raise Error("Growing the native editor must reflow its neighbor")
    var grown = map.app.component.state.camera.rect(map.app.component.document.world_bounds(4))
    var lower_edge = Point(grown.x + grown.width / 2, grown.y + grown.height - 2)
    if map.app.component.publication.hit_object(lower_edge) != 4:
        raise Error("Draft growth must republish hittable geometry after local text delivery")
    map.finish_edit(True)
    if encode(map.doc) != edit_before:
        raise Error("Cancelling a grown editor changed semantic content")
    map.select(5)
    source = map.app.component.state.camera.rect(map.app.component.document.world_bounds(5))
    event.kind = POINTER_DOWN_KIND
    event.position = Point(source.x + source.width - 3, source.y + source.height - 3)
    _ = map.dispatch(event)
    if map.mode != MapMode.SPACING:
        raise Error("Shared resize handle did not enter spacing transaction")
    event.kind = POINTER_MOVE_KIND
    event.position.x += 60
    _ = map.dispatch(event)
    if encode(map.doc) != before or not map.app.component.has_destination:
        raise Error("Spacing preview mutated content or failed publication")
    event.kind = POINTER_CANCEL_KIND
    _ = map.dispatch(event)
    if encode(map.doc) != before or map.history.generation != generation:
        raise Error("Spacing cancellation changed content/history")
    map.select(5)
    map.begin_move()
    map.close_search()
    map.propose(6, 0)
    # A queued proposal must not survive a concurrent semantic generation.
    var concurrent = map.doc
    concurrent.topics[0].text = "Concurrent root"
    _ = map.history.commit(map.doc, concurrent, map.history.generation)
    map.finish_move()
    if map.doc.topics[map.doc.at(5)].parent != 4:
        raise Error("Stale queued destination committed")
    map.execute(MapCommand.EDIT)
    event = Event()
    event.kind = COMPOSITION_UPDATE_KIND
    event.text = "かな"
    _ = map.dispatch(event)
    event.kind = KEY_DOWN_KIND
    event.key = KEY_ESCAPE
    _ = map.dispatch(event)
    if map.mode != MapMode.EDIT:
        raise Error("Composition Escape escaped the ordinary editor")
    event.kind = COMPOSITION_END_KIND
    _ = map.dispatch(event)
    map.finish_edit(True)
    map.execute(MapCommand.EDIT)
    concurrent = map.doc
    concurrent.topics[0].text = "Newer work must survive stale editor"
    _ = map.history.commit(map.doc, concurrent, map.history.generation)
    before = encode(map.doc)
    map.finish_edit()
    if encode(map.doc) != before or map.mode != MapMode.IDLE:
        raise Error("Stale editor rolled back newer work")
    map.select(5)
    event.kind = KEY_DOWN_KIND
    event.key = KEY_F6
    _ = map.dispatch(event)
    event.key = KEY_ENTER
    _ = map.dispatch(event)
    if map.mode != MapMode.PALETTE:
        raise Error("Keyboard focus exit cannot open Commands")
    var overlay = map.app.component.build(map.app.root_bounds)
    if not overlay.validate():
        raise Error("Search overlay contains invalid published geometry or IDs")
    event.kind = TEXT_INPUT_KIND
    event.text = "Move branch"
    _ = map.dispatch(event)
    event.kind = KEY_DOWN_KIND
    event.key = KEY_ENTER
    _ = map.dispatch(event)
    event.kind = TEXT_INPUT_KIND
    event.text = "Research"
    _ = map.dispatch(event)
    event.kind = KEY_DOWN_KIND
    event.key = KEY_ENTER
    _ = map.dispatch(event)
    if map.mode != MapMode.MOVE or map.destination != 2:
        raise Error("Keyboard destination selection unavailable")
    event.key = KEY_ESCAPE
    _ = map.dispatch(event)
    event.key = KEY_TAB
    _ = map.dispatch(event)
    if map.mode != MapMode.EDIT:
        raise Error("Focus failed to return to map after keyboard destination")
    map.finish_edit(True)
    event = Event()
    event.kind = KEY_DOWN_KIND
    event.key = 115
    event.modifiers = MOD_COMMAND | MOD_SHIFT
    _ = map.dispatch(event)
    if map.pending != MapCommand.SAVE_AS:
        raise Error("Save As shortcut unavailable")
    map.pending = MapCommand.NONE
    map.execute(MapCommand.SAVE_AS)
    if map.pending != MapCommand.SAVE_AS:
        raise Error("Save As command unavailable")
    map = MindMapApp(large_map(1000))
    if map.app.component.state.camera.zoom != 1 or map.app.paint().count() >= 1000:
        raise Error("Large maps must open at readable topic scale with viewport culling")
    if map.app.component.edge_scene().count() > 40:
        raise Error("Culled tree must paint one shared trunk and only visible child stubs")
    map.app.component.state.selected_edge = 500
    var selected_scene = map.app.component.edge_scene()
    if selected_scene.count() > 46 or selected_scene.commands[selected_scene.count() - 2].id != 500:
        raise Error("Selecting a dense edge must paint its complete route above the trunk")
    print("mindmap app: real canvas text event, keyboard create, semantic preview/cancel/commit/undo PASS")

    var dense = MindMapApp(large_map(9))
    dense.select(9)
    dense.begin_move()
    dense.close_search()
    dense.propose(2, 0)
    if not dense.app.component.has_destination or dense.doc.topics[dense.doc.at(9)].parent != dense.doc.root:
        raise Error("Reparent preview across the route threshold lost its destination")
    dense.finish_move()
    if dense.doc.topics[dense.doc.at(9)].parent != 2:
        raise Error("Dense move did not commit")
    dense.execute(MapCommand.UNDO)
    if dense.doc.topics[dense.doc.at(9)].parent != dense.doc.root:
        raise Error("Dense move did not undo")
