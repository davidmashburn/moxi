"""A serialized scratchpad host. Only the trusted UI dispatches decisions."""

from std.ffi import external_call
from moxi.capability_bus import CapabilityBus
from moxi.capability_types import (
    CapabilityDescriptor, CapabilityInvocation, CALLER_AGENT, CAPABILITY_OK,
    SIDE_EFFECT_LOCAL,
)
from moxi.json import json_quote
from moxi.accessibility import AccessibilitySnapshot
from mojj.strings import Expr
from mojj.incremental import SquareMean, SquareMeanResult
from ymo.any import any_int, any_string, bytes_payload
from ymo.doc import Doc, Edit, delete_edit, insert_any_edit
from ymo.journal import Journal, Request
from ymo.observed import apply_observed_array_update
from proposer import Proposer, Turn, answer, ADD, PHRASE
from panel import PanelState, SET_SEVEN, REOPEN, RESET, PROPOSE, REJECT, ACCEPT

comptime STREAM = 1
comptime HUMAN = 1
comptime PEER = 2
comptime SCRIPT = 3
comptime ROOT = "scratchpad"
comptime KIND = "array"
comptime STALE = "Inputs changed. Request a new proposal."
comptime DENIED = "Permission denied."
comptime INVALID = "Unsupported proposal."
comptime APPLIED = "Added sum of squares."
comptime DUPLICATE = "Already applied."
comptime RECOVERED = "Could not confirm the edit. Reloaded the last saved revision."
comptime UNAVAILABLE = "Check the file or wait for the lock, then choose Reopen."
comptime CHECKPOINT_INTERVAL = 32
# The UI dispatches and follows on the main thread. Do not inherit the
# provider's two-second lock wait for each interactive storage operation.
comptime BUSY_MS = 25
# Host IDs are nonnegative. Retire calculations immediately on workspace loss.
comptime NO_SESSION = -1


def _inputs() raises -> List[Edit]:
    var edits = List[Edit]()
    for i in range(5):
        edits.append(insert_any_edit(i, any_int(i + 1)))
    return edits^


def _host_id() -> Int:
    # Stable for the life of a proposal. Never derive it from a revision,
    # since rejecting and proposing again can leave the revision unchanged.
    var value = Int64(0)
    external_call["sqlite3_randomness", NoneType](Int32(8), Pointer(to=value))
    return Int(value) & 0x7fffffffffffffff


struct Suggestion(ImplicitlyCopyable):
    var command: Int
    var revision: Int
    var session: Int
    var operation: String
    var phrase: String

    def __init__(out self, revision: Int, session: Int):
        self.command = _host_id()
        self.revision = revision
        self.session = session
        self.operation = ADD
        self.phrase = PHRASE

    def body(self) -> String:
        return String(
            "[", self.session, ",", self.revision, ",", json_quote(self.operation),
            ",", json_quote(self.phrase), "]",
        )


def _number(x: Float64) -> String:
    if abs(x) <= 9_007_199_254_740_992.0 and Float64(Int(x)) == x:
        return String(Int(x))
    return String(x)


struct Calculation:
    """Validate and evaluate a single durable document, independent of UI state."""

    var values: List[Float64]
    var metrics: List[String]
    var square_mean: Float64
    var extra: String

    def __init__(out self, doc: Doc) raises:
        # A single root keeps reset atomic. The optional sixth element is
        # the approved phrase, never its derived numerical result.
        var count = doc.any_length()
        if count != 5 and count != 6:
            raise Error("unexpected scratchpad shape")
        var data = List[Float64]()
        for i in range(5):
            var cell = doc.get_any(i)
            if cell.tag != any_int(0).tag:
                raise Error("expected integer input")
            data.append(Float64(cell.number))
        var extra = String()
        if count == 6:
            var phrase = doc.get_any(5)
            if phrase.tag != any_string(PHRASE).tag or phrase.text != PHRASE:
                raise Error("unrecognized expression")
            extra = _number(Expr[PHRASE].reduce(data))
        self.square_mean = Expr["mean of square"].reduce(data)
        self.metrics = [
            _number(Expr["sum"].reduce(data)), _number(Expr["mean"].reduce(data)),
            _number(self.square_mean), _number(Expr["maximum insert"].reduce(data)),
        ]
        self.extra = extra^
        self.values = data^


def inspect_revision(path: String, requested: String = "") raises -> String:
    """Read one committed prefix. Never create, seed or advance a workspace."""
    var db = Journal(path, read_only=True)
    var head = db.head()
    var seq = Int(requested) if requested else head
    if seq <= 0 or seq > head or (requested and String(seq) != requested):
        raise Error("expected a saved revision between 1 and " + String(head))
    _ = db.prefix(seq)
    var doc = db.restore(STREAM, HUMAN, ROOT, KIND, seq)
    var view = Calculation(doc)
    return String(
        '{"head":', head, ',"revision":', seq, ',"document":', doc.to_json(),
        ',"sum":', view.metrics[0], ',"mean":', view.metrics[1],
        ',"mean_of_squares":', view.metrics[2], ',"maximum":', view.metrics[3],
        ',"sum_of_squares":', view.extra if view.extra else "null", '}',
    )


struct Scratchpad:
    var path: String
    var offline: Bool
    var workspace: Int
    var history: Int
    var revision: Int
    var session: Int
    var left: Doc
    var right: Doc
    var reducer: SquareMean
    var proposer: Proposer
    var bus: CapabilityBus
    var pending: Bool
    var suggestion: Suggestion
    var observed: String
    var diagnostic: String
    var values: List[Float64]
    var metrics: List[String]
    var extra: String

    # The probe records only its generated data. Interactive sessions keep
    # no update log here and never write trace files.
    var recording: Bool
    var events: String

    def __init__(out self, path: String, *, recording: Bool = False) raises:
        self.recording = recording
        self.events = ""
        self.path = path
        self.offline = False
        self.workspace = 0
        self.history = 0
        self.revision = 0
        self.session = NO_SESSION
        self.left = Doc(HUMAN, ROOT, KIND)
        self.right = Doc(PEER, ROOT, KIND)
        self.reducer = SquareMean()
        self.proposer = Proposer()
        self.bus = CapabilityBus()
        self.pending = False
        self.suggestion = Suggestion(0, 0)
        self.observed = ""
        self.diagnostic = ""
        self.values = List[Float64]()
        self.metrics = List[String]()
        self.extra = ""
        _ = self.bus.register(CapabilityDescriptor(
            ADD, "Add one compiled expression", SIDE_EFFECT_LOCAL, True, True
        ))
        self.reopen()

    def _record(mut self, kind: String, revision: Int, var payload: String = ""):
        if self.recording:
            if self.events:
                self.events += ","
            self.events += String("[", json_quote(kind), ",", revision, ",", json_quote(payload), "]")

    def _sync(mut self, seq: Int) raises:
        # Capture the actual messages in delivery order. Neither replica
        # sees the other peer's update while calculating its outgoing diff.
        var to_right = self.left.encode_diff(self.right.encode_state_vector())
        var to_left = self.right.encode_diff(self.left.encode_state_vector())
        var peer_delta = apply_observed_array_update(self.right, to_right)
        if self.recording:
            self._record("to_peer", seq, bytes_payload(to_right))
            if peer_delta:
                self._record("peer_delta", seq, peer_delta)
        var host_delta = apply_observed_array_update(self.left, to_left)
        if self.recording:
            self._record("to_host", seq, bytes_payload(to_left))
            if host_delta:
                self._record("host_delta", seq, host_delta)

    def _journal(self) raises -> Journal:
        return Journal(self.path, expected=self.workspace, busy_ms=BUSY_MS)

    def _verify_history(self, db: Journal) raises:
        # A restored backup can have the same workspace ID and head but
        # different inputs. Check the prefix through the displayed revision.
        if self.revision and db.prefix(self.revision) != self.history:
            raise Error("workspace history diverged")

    def _pause(mut self):
        # The last published values and metrics are display-only until a
        # verified reopen. Drop authority to act on any outstanding review.
        self.proposer.close()
        self.pending = False
        self.session = NO_SESSION
        self.offline = True
        self.diagnostic = UNAVAILABLE

    def follow_once(mut self) -> Bool:
        if self.offline:
            return False
        try:
            return self.refresh()
        except:
            self._pause()
            return True

    def refresh(mut self) raises -> Bool:
        """Follow another window without sharing the local review session."""
        var db = self._journal()
        if db.head() == self.revision:
            self._verify_history(db)
            return False
        var reviewing = self.pending
        self.reopen()
        self.diagnostic = STALE if reviewing else "Updated from another window."
        return True

    def reopen(mut self) raises:
        var db = self._journal()
        db.audit()
        if self.workspace == 0 and db.head() == 0:
            _ = db.edit(Request(STREAM, HUMAN, 1, "seed"), 0, ROOT, KIND, _inputs())
        var seq = db.head()
        self._verify_history(db)
        self.workspace = db.identity()
        var history = db.prefix(seq)
        self.left = db.restore(STREAM, HUMAN, ROOT, KIND, seq)
        self.right = Doc(PEER, ROOT, KIND)
        self._record("restore", seq)
        self._sync(seq)
        self.proposer.close()
        self.session = _host_id()
        self.proposer.session = self.session
        self.pending = False
        self.reducer = SquareMean(self.session)
        self.diagnostic = "Restored from local history."
        self._publish(seq, history)
        self.offline = False

    def _publish(mut self, seq: Int, history: Int) raises:
        if self.left.to_json() != self.right.to_json():
            raise Error("replicas did not converge")
        var view = Calculation(self.left)
        var value = self.reducer.update(seq, view.values)
        if value != view.square_mean:
            raise Error("incremental result differs from batch")
        self.metrics = view.metrics.copy()
        self.extra = view.extra
        self.values = view.values.copy()
        self.history = history
        self.revision = seq
        if not self.complete(self.reducer.result()):
            raise Error("unexpected evaluation version")

    def complete(mut self, result: SquareMeanResult) -> Bool:
        # The result type fixes the evaluator and numerical settings.
        if (
            self.session == NO_SESSION or result.dataset_version != self.session
            or result.revision != self.revision
        ):
            return False
        self.metrics[2] = _number(result.value)
        self._record("evaluated", self.revision, self.metrics[2])
        return True

    def _commit(mut self, req: Request, edits: List[Edit]) raises:
        var db = self._journal()
        self._verify_history(db)
        var seq = db.edit(req, self.revision, ROOT, KIND, edits)
        var history = db.prefix(seq)
        var update = db.read(seq, STREAM)
        if req.actor == PEER:
            self.right.apply_update(update)
        else:
            self.left.apply_update(update)
        if self.recording:
            self._record("commit", seq, bytes_payload(update))
        self._sync(seq)
        self._publish(seq, history)

    def decide(mut self, proposal: Suggestion, approved: Bool) raises -> String:
        if self.offline:
            return UNAVAILABLE
        var req = Request(STREAM, SCRIPT, proposal.command, proposal.body())
        var db = self._journal()
        self._verify_history(db)
        var edits: List[Edit] = [insert_any_edit(5, any_string(PHRASE))]
        if db.edit_receipt(req, ROOT, KIND, edits) > 0:
            if db.head() != self.revision:
                self.reopen()
            return DUPLICATE
        if proposal.operation != ADD or proposal.phrase != PHRASE:
            return INVALID
        if db.head() != self.revision:
            self.reopen()
            return STALE
        if proposal.session != self.session or proposal.revision != self.revision:
            return STALE
        if (
            not self.pending or self.extra or proposal.command != self.suggestion.command
            or proposal.body() != self.suggestion.body()
        ):
            return DENIED
        var call = CapabilityInvocation(
            String(proposal.command), ADD, CALLER_AGENT, proposal.body()
        )
        if approved:
            call.set_approval(self.bus.issue_approval(call, "scratchpad.review"))
        var lease = self.bus.authorize(call)
        if lease.status != CAPABILITY_OK:
            self.bus.clear_approval()
            return DENIED
        try:
            self._commit(req, edits)
        finally:
            _ = self.bus.complete(ADD, lease.lease_token)
        return APPLIED

    def reply(mut self, turn: Turn, output: String) raises -> Bool:
        if self.offline:
            return False
        if not self.proposer.accept_reply(turn, output):
            self.diagnostic = INVALID
            return False
        if turn.revision != self.revision or self.pending or self.extra:
            self.diagnostic = STALE
            return False
        self._record("proposed", turn.revision, PHRASE)
        self.suggestion = Suggestion(turn.revision, self.session)
        self.observed = String("revision ", turn.revision, "   ", self.left.to_json())
        self.pending = True
        self.diagnostic = ""
        return True

    def dispatch_visible(mut self, action: Int, ax: AccessibilitySnapshot) raises:
        try:
            if action == PROPOSE and not self.offline:
                var observation = self.observe(ax)
                self.dispatch(action, observation)
            else:
                self.dispatch(action)
        except:
            # dispatch already tried to restore after any failed write.
            # A second failure must not terminate an interactive session.
            self._pause()

    def dispatch(mut self, action: Int, observation: String = "") raises:
        # Both native controls and headless peers must explicitly reopen.
        if self.offline and action != REOPEN:
            return
        var before = self.revision
        try:
            self._dispatch(action, observation)
        except:
            # Failed writes and lost acknowledgements take the same path.
            # Never publish the candidate or automatically retry an edit.
            # A failed restore itself propagates to the caller.
            self.reopen()
            self.diagnostic = RECOVERED
            return
        if self.revision > before and self.revision % CHECKPOINT_INTERVAL == 0:
            try:
                _ = self._journal().checkpoint(STREAM, HUMAN, ROOT, KIND)
            except:
                self.diagnostic += " Checkpoint skipped. History is intact."

    def _dispatch(mut self, action: Int, observation: String) raises:
        if action == SET_SEVEN and self.values[2] == 3:
            self._commit(
                Request(STREAM, PEER, _host_id(), "replace:2:7"),
                [delete_edit(2, 1), insert_any_edit(2, any_int(7))],
            )
            self.diagnostic = "Peer changed the third value to 7."
        elif action == RESET:
            var edits = _inputs()
            edits.insert(0, delete_edit(0, self.left.any_length()))
            self._commit(Request(STREAM, HUMAN, _host_id(), "reset"), edits)
            self.proposer.close()
            self.pending = False
            self.diagnostic = "Reset saved as a new revision."
        elif action == REOPEN:
            self.reopen()
        elif action == PROPOSE and not self.pending and not self.extra:
            var view = observation if observation else self.left.to_json()
            var turn = self.proposer.start(self.revision, view)
            _ = self.reply(turn, answer(turn.revision))
        elif action == REJECT and self.pending:
            self.pending = False
            self.diagnostic = "Rejected. No changes saved."
            self._record("rejected", self.revision)
        elif action == ACCEPT and self.pending:
            var proposal = self.suggestion
            self._record("accept_requested", proposal.revision)
            self.diagnostic = self.decide(proposal, True)
            self._record("decision", self.revision, self.diagnostic)
            self.pending = False

    def state(self) -> PanelState:
        var cells = List[Int]()
        for v in self.values:
            cells.append(Int(v))
        var state = PanelState(cells^, self.metrics.copy(), String(self.revision), True, "2 peers")
        state.offline = self.offline
        state.sum_squares = self.extra
        state.pending = self.pending
        state.author = "Scripted agent"
        state.observed = self.observed
        state.diagnostic = self.diagnostic
        return state^

    def observe(self, ax: AccessibilitySnapshot) raises -> String:
        var result = String(
            '{"revision":', self.revision, ',"document":', self.left.to_json(),
            ',"expressions":[', json_quote(Expr["sum"].describe()), ",",
            json_quote(Expr["mean"].describe()), ",",
            json_quote(Expr["mean of square"].describe()), ",",
            json_quote(Expr["maximum insert"].describe()),
        )
        if self.extra:
            result += "," + json_quote(Expr[PHRASE].describe())
        result += '],"controls":['
        for i in range(len(ax.nodes)):
            var node = ax.node(i)
            if i:
                result += ","
            result += String(
                '[', node.id, ',', node.role, ',', json_quote(node.label), ',',
                json_quote(node.value), ',', Int(node.focused), ',', Int(node.enabled), ',', node.actions, ']'
            )
        return result + "]}"
