"""Two explicitly assigned mouse seats on a flat, single-camera Canvas."""

from std.collections import Dict, List
from moxi import (
    Color, Rect, Scene, DRAG_UPDATE_KIND, Event, POINTER_CANCEL_KIND, POINTER_DOWN_KIND,
    POINTER_MOVE_KIND, POINTER_UP_KIND,
)
from moxi_canvas import (
    Camera, CanvasCommand, CanvasDocument, CanvasSnapshot, CanvasState,
    ObjectKind, SessionKind,
)
from moxi_canvas.surface import HEADER_HEIGHT
from packets import Action, Contact, Device, Packet, Source


@fieldwise_init
struct Seat(Movable):
    var owner: Device
    var connected: Bool
    var contact: Contact
    var revision: Int
    var state: CanvasState

    def dragging(self) -> Bool:
        return self.state.session == SessionKind.MOVE


struct SeatCanvas:
    var document: CanvasDocument
    # The idle reducer owns the camera and the only populated history.
    var shared: CanvasState
    var seats: List[Seat]
    var revisions: Dict[Int, Int]
    var conflicts: Int
    var merged: Bool

    def __init__(out self, document: CanvasDocument, camera: Camera, *, merged: Bool = False) raises:
        if document.ports or document.edges:
            raise Error("Move trial requires plain nodes")
        for obj in document.objects:
            if obj.parent >= 0 or obj.kind != ObjectKind.NODE:
                raise Error("Move trial requires independent nodes")
        self.document = document
        self.shared = CanvasState(camera)
        self.seats = List[Seat]()
        self.revisions = Dict[Int, Int]()
        self.conflicts = 0
        self.merged = merged
        for i in range(1 if merged else 2):
            var empty = Device(i, 0, -1)
            self.seats.append(Seat(empty, False, Contact(empty, 0, -1), 0, CanvasState(camera)))
        if merged:
            _ = self.join(Device(0, 0, 0))

    def join(mut self, owner: Device) -> Bool:
        if owner.seat < 0 or owner.seat >= len(self.seats) or owner.device < 0:
            return False
        ref seat = self.seats[owner.seat]
        if seat.connected or owner.epoch <= seat.owner.epoch or (self.merged and owner.device != 0):
            return False
        seat.owner = owner
        seat.connected = True
        seat.contact = Contact(owner, 0, -1)
        seat.state = CanvasState(self.shared.camera)
        return True

    def preview(self) -> CanvasDocument:
        var doc = self.document
        # Show at most one translation per node. Seat order breaks display
        # ties only. Either participant can still commit first.
        var shown = -1
        for i in range(len(self.seats)):
            ref seat = self.seats[i]
            if seat.dragging() and seat.state.active and seat.state.focus != shown:
                doc = seat.state.preview(doc)
                shown = seat.state.focus
        return doc^

    def paint_selections(self, mut scene: Scene, published: CanvasSnapshot):
        """One cyan disk or two amber bars, tied to the projected panel."""
        if self.merged:
            return
        scene.push_clip(0, self.shared.camera.viewport)
        for i in range(len(published.ids)):
            var target = published.ids[i]
            var bounds = published.bounds[i]
            if self.seats[0].state.is_selected(target):
                scene.append_rounded_rect(target, Rect(bounds.x + 8, bounds.y - 5, 12, 12),
                                          Color(0.32, 0.9, 1, 1), 6)
            if self.seats[1].state.is_selected(target):
                for offset in range(2):
                    var x = bounds.x + bounds.width - 24 + Float32(offset * 9)
                    scene.append_rect(target, Rect(x, bounds.y - 5, 6, 12),
                                      Color(1, 0.72, 0.22, 1))
        scene.pop_clip()

    def _changed(mut self, target: Int):
        self.revisions[target] = self.document.revision
        for i in range(len(self.seats)):
            ref seat = self.seats[i]
            if seat.state.is_selected(target) and target not in self.document.object_index:
                seat.state = CanvasState(self.shared.camera)
            elif seat.dragging():
                if seat.revision != self.revisions.get(seat.state.focus, 0):
                    seat.state.cancel()
                    self.conflicts += 1
                else:
                    # Only this adapter writes the flat document. A different
                    # node changed, so keep this gesture's original delta.
                    seat.state.base_revision = self.document.revision

    def retire(mut self, target: Int) -> Bool:
        if target not in self.document.object_index:
            return False
        self.shared.select(target)
        _ = self.shared.dispatch(CanvasCommand.DELETE, self.document)
        self._changed(target)
        return True

    def travel(mut self, command: CanvasCommand) -> Bool:
        if command != CanvasCommand.UNDO and command != CanvasCommand.REDO:
            return False
        if not self.shared.dispatch(command, self.document):
            return False
        # History replaces the entire document. Preserve selection only
        # for surviving nodes and never resume a capture across replacement.
        for i in range(len(self.seats)):
            ref state = self.seats[i].state
            state.cancel()
            if state.focus not in self.document.object_index:
                state = CanvasState(self.shared.camera)
        return True

    def mouse(mut self, event: Event) raises -> Int:
        if not self.merged:
            return -1
        ref seat = self.seats[0]
        var generation = seat.contact.generation
        if event.kind == POINTER_DOWN_KIND:
            generation += 1
        var row = Packet(event, seat.owner, generation, Source.MERGED_MOUSE)
        if generation < 0:
            return -1
        return self.dispatch(row)

    def dispatch(mut self, row: Packet) raises -> Int:
        """Return the routed node, or -1 for an ignored packet."""
        row.validate()
        var owner = row.contact.owner
        if owner.seat < 0 or owner.seat >= len(self.seats):
            return -1
        ref seat = self.seats[owner.seat]
        if not seat.connected or owner != seat.owner:
            return -1
        if row.source != (Source.MERGED_MOUSE if self.merged else Source.MOUSE):
            return -1
        if row.action == Action.DISCONNECT:
            seat.state = CanvasState(self.shared.camera)
            seat.connected = False
            return -1
        if row.action != Action.INPUT or row.samples or row.contact.pointer < 0:
            return -1
        var event = row.event
        if event.kind == POINTER_DOWN_KIND:
            if row.contact.generation <= seat.contact.generation:
                return -1
            # A mouse supplies one stream. Ambiguous double-down drops the
            # preview and consumes the generation without transferring it.
            seat.contact = row.contact
            if seat.dragging():
                seat.state.cancel()
                return -1
            var camera = self.shared.camera
            if not camera.viewport.contains(event.position):
                return -1
            var visible = self.preview()
            var target = CanvasSnapshot(visible, camera).hit_object(event.position)
            ref state = self.seats[owner.seat].state
            state.camera = camera
            state.select(target)
            if target < 0:
                return -1
            var bounds = camera.rect(visible.world_bounds(target))
            if event.position.y <= bounds.y + Float32(HEADER_HEIGHT) * Float32(camera.zoom):
                self.seats[owner.seat].revision = self.revisions.get(target, 0)
                state.begin(self.document, SessionKind.MOVE, event.position, event.pointer_id)
            return target
        if not seat.dragging() or seat.contact != row.contact:
            return -1
        var target = seat.state.focus
        if event.kind == POINTER_MOVE_KIND or event.kind == DRAG_UPDATE_KIND:
            _ = seat.state.motion(self.document, event.position, event.pointer_id)
        elif event.kind == POINTER_CANCEL_KIND:
            seat.state.cancel()
        elif event.kind == POINTER_UP_KIND:
            # CanvasState.commit checks the document revision, records exactly
            # one changed preview and leaves clicks out of the history.
            swap(self.shared.history, seat.state.history)
            var changed = seat.state.commit(self.document)
            swap(self.shared.history, seat.state.history)
            if changed:
                self._changed(target)
        else:
            return -1
        return target
