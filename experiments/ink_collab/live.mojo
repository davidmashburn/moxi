"""One Ink artist on one event loop. Sharing includes history."""

from ymo.lifecycle import new_client_id
from last_paint import LastPaint
from mailbox import Mailbox
from persistence import Persistence
from replica import DEFAULT_RGB, LEFT_WING, RIGHT_WING
from session import Editor
from workspace import (
    Workspace, A_LEFT, A_RIGHT, A_UNDO, SUGGEST, PAIR, PREVIEW,
    CONFIRM, DISCARD, REFRESH, PIN, FIRST_PIN, SECOND_PIN,
    RESTORE_LEFT, RESTORE_RIGHT, KEEP, TEAL, IRIS,
)


comptime RECEIVE = 120
comptime SHARE = 121
comptime PAUSE = 122
comptime TOO_LARGE = "Saved locally. History too large to share. Start a new edition."


def private_path(room: String, box: Mailbox) -> String:
    # A copy of another room's local session has a different directory name.
    return String(room, "/../ink-local-", box._mine)


struct Live:
    var member: Int
    var online: Bool
    var generation: Int
    var w: Workspace
    var last: LastPaint
    var _mail: Mailbox
    var _local: Persistence

    @no_inline
    def __init__(out self, room: String, svg: String, member: Int) raises:
        self.member = member
        self.online = False
        self.generation = 0
        self.last = LastPaint()
        self._mail = Mailbox(room, svg, member)
        self._local = Persistence(private_path(room, self._mail), svg)
        self.w = self._local.restore()
        self._resume()

    @no_inline
    def _resume(mut self) raises:
        # Reuse the offline A-side command path. The second editor stays
        # empty and disconnected. No peer ever reads this private log.
        if self.w.connected or self.w.b.replica.version(LEFT_WING) or self.w.b.replica.version(RIGHT_WING):
            raise Error("Expected a single-artist log")
        if self._local._seq == 0:
            var fresh = new_client_id()
            while fresh <= 2:
                fresh = new_client_id()
            self.w.a = Editor(fresh)
        self._mail.restore_own(self.w.a.replica)
        self._check_writer()
        self._local.save(self.w)
        self.w.status = "You choose when to start sharing."

    def sent(self) -> Int:
        return self._mail.published

    def seen(self) -> Int:
        return self._mail.received

    def _check_writer(self) raises:
        ref doc = self.w.a.replica._doc
        if doc.store.state(doc.store.client_id):
            raise Error("Writer ID in use. Reopen with a new ID.")

    @no_inline
    def poll(mut self) raises -> Bool:
        if not self.online:
            return False
        return self._receive()

    @no_inline
    def _receive(mut self) raises -> Bool:
        ref doc = self.w.a.replica._doc
        var clock = doc.store.state(doc.store.client_id)
        if not self._mail.poll(self.w.a.replica):
            return False
        ref current = self.w.a.replica._doc
        if current.store.state(current.store.client_id) != clock:
            raise Error("Writer ID conflict. Reopen before continuing.")
        self.last.observe_remote(self.w.a)
        if self.w.a.stale():
            self.w.preview = False
            self.w.status = "The drawing changed. Review your color again."
        elif self.last.available(LEFT_WING) or self.last.available(RIGHT_WING):
            self.w.status = "A peer replaced your paint. Try yours again?"
        else:
            self.w.status = "Received the other artist’s drawing."
        self._local.save(self.w)
        return True

    def _remember(mut self, wing: Int, undo: Bool) raises:
        if undo:
            self.last.forget(wing)
        else:
            self.last.observe_local(self.w.a, wing)

    @no_inline
    def _publish(mut self) raises -> Bool:
        if self._mail.publish_if_fits(self.w.a.replica):
            return True
        # The local save succeeded. Invalidate queued actions on the
        # old sharing state and keep the artist's working copy open.
        if self.online:
            self.generation += 1
        self.online = False
        self.w.status = TOO_LARGE
        return False

    @no_inline
    def dispatch(mut self, action: Int, request: Int, generation: Int,
                 pins: Int, offers: Int) raises:
        if generation != self.generation:
            return
        if action == RECEIVE:
            if not self.online and not self._receive():
                self.w.status = "No new edits from the other artist."
            return
        if action == SHARE or action == PAUSE:
            # Same intent across a redraw. Repeated Pause cannot publish.
            if self.online == (action == SHARE):
                return
            self.generation += 1
            if action == PAUSE:
                self.online = False
                self.w.status = "Sharing paused. New edits will wait until you resume."
            else:
                # Publish first. The other artist can still be offline.
                self._local.check_current()
                if not self._publish():
                    return
                self.online = True
                self.w.status = "Sharing new edits with this room."
                _ = self.poll()
            return
        # Pull before a consequential decision. A peer can still publish
        # after this observation, just like a disconnected concurrent edit.
        if action in [CONFIRM, RESTORE_LEFT, RESTORE_RIGHT, KEEP]:
            _ = self.poll()
        var left = self.w.a.replica.version(LEFT_WING)
        var right = self.w.a.replica.version(RIGHT_WING)
        if action == A_LEFT or action == A_RIGHT:
            var wing = LEFT_WING if action == A_LEFT else RIGHT_WING
            var pigment = TEAL if self.member == 1 else IRIS
            if self.w.a.replica.color(wing) == pigment:
                pigment = DEFAULT_RGB
            if not self.w.a.paint(wing, pigment):
                return
            self.w.status = "Gold restored." if pigment == DEFAULT_RGB else "Paint applied. Repeat for gold."
        elif action == RESTORE_LEFT or action == RESTORE_RIGHT:
            var wing = LEFT_WING if action == RESTORE_LEFT else RIGHT_WING
            if not self.last.reapply(self.w.a, wing, offers):
                return
            self.w.status = "Reapplied your color as a new edit."
        elif action == KEEP:
            if offers == self.last.revision:
                for wing in [LEFT_WING, RIGHT_WING]:
                    if self.last.available(wing):
                        self.last.forget(wing)
                self.w.status = "Kept the current colors."
            return
        elif action in [A_UNDO, SUGGEST, PAIR, PREVIEW, CONFIRM, DISCARD,
                        REFRESH, PIN, FIRST_PIN, SECOND_PIN]:
            var was_preview = self.w.preview
            self.w.dispatch(action, request, generation, pins)
            if action == PREVIEW and was_preview and not self.w.preview:
                self.w.status = "Showing your committed drawing."
            if action in [SUGGEST, PAIR, REFRESH] and self.w.a.pending != request:
                self.w.status = "Preview the suggestion on your drawing."
            if action in [FIRST_PIN, SECOND_PIN] and self.w.a.pending != request:
                self.w.status = "Reviewing a pinned color privately."
        else:
            return
        var new_left = left != self.w.a.replica.version(LEFT_WING)
        var new_right = right != self.w.a.replica.version(RIGHT_WING)
        if new_left:
            self._remember(LEFT_WING, action == A_UNDO)
        if new_right:
            self._remember(RIGHT_WING, action == A_UNDO)
        if self.w.a.stale():
            self.w.preview = False
            self.w.status = "The drawing changed. Review your color again."
        if action == CONFIRM and new_left:
            self.w.status = "Accepted. Undo to restore the prior fill."
        # Persist before publication. Failure stops the event loop. Reopen
        # offline, inspect the durable state and explicitly resume sharing.
        self._local.save(self.w)
        if self.online and (new_left or new_right):
            _ = self._publish()
