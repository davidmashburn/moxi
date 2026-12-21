"""One scripted provider and a host-owned request scope. No mutation authority."""

from moxi.conversation import ConversationContext
from moxi.json import json_quote
from moxi.tasks import RequestHandle, RequestScheduler, TASK_COMPLETED

comptime ADD = "analysis.add_expression"
comptime PHRASE = "sum of square"
comptime _PROPOSAL = 1
comptime _OWNER = 1


def answer(revision: Int) -> String:
    """The entire output language for this trial is one canonical JSON object."""
    return String(
        '{"expected_revision":', revision, ',"operation":', json_quote(ADD),
        ',"expression":', json_quote(PHRASE), '}',
    )


@fieldwise_init
struct Turn(ImplicitlyCopyable):
    var session: Int
    var handle: RequestHandle
    var revision: Int
    var prompt: String


struct Proposer:
    var session: Int
    var requests: RequestScheduler
    var conversation: ConversationContext

    def __init__(out self):
        self.session = 0
        self.requests = RequestScheduler()
        self.conversation = ConversationContext()

    def close(mut self):
        _ = self.requests.unmount_scope(_OWNER)
        while self.requests.ready_count():
            _ = self.requests.pop_ready()
        self.conversation.clear()

    def start(mut self, revision: Int, observation: String) raises -> Turn:
        var scope = self.requests.mount_scope(_OWNER)
        var handle = self.requests.request_in_scope(scope, _PROPOSAL, ADD, 0)
        if not handle.is_valid():
            raise Error("proposal queue unavailable")
        # Only retain this exchange. A provider sees an immutable projection.
        self.conversation.clear()
        self.conversation.append_turn("user", "Suggest a sum of squares.")
        return Turn(self.session, handle, revision, self.conversation.turn_payload(observation))

    def accept_reply(mut self, turn: Turn, reply: String) -> Bool:
        if turn.session != self.session:
            return False
        if not self.requests.complete(turn.handle, TASK_COMPLETED, reply):
            return False
        while self.requests.ready_count():
            var result = self.requests.pop_ready()
            if not result.matches(turn.handle) or not self.requests.should_deliver(result):
                continue
            # Exact match also excludes duplicate fields, trailing data,
            # arbitrary CRDT bytes and self-issued approval tokens.
            if result.status != TASK_COMPLETED or result.payload != answer(turn.revision):
                return False
            self.conversation.append_turn("assistant", result.payload)
            return True
        return False
