"""Trusted palette adapter. A local worker gets colors and returns one integer."""

from moxi import CALLER_AGENT
from delayed import Host, Query, IDLE
from replica import LEFT_WING, RIGHT_WING
from session import DENIED, NO_REQUEST

comptime RELEASE = "ink.palette.release"
comptime _SCHEMA = (
    '{"type":"object","required":["wings"],"properties":{"wings":'
    '{"type":"array","items":{"type":"integer","enum":[0,1]},'
    '"minItems":1,"maxItems":2,"uniqueItems":true}},"additionalProperties":false}'
)


@fieldwise_init
struct Review(ImplicitlyCopyable):
    """Host UI snapshot. Never pass this or the query handle to the script."""

    var handle: String
    var request: Int
    var target: Int
    var paired: Bool
    var observed: Int
    var suggested: Int


struct PaletteHost(Movable):
    var _host: Host

    def __init__(out self, client: Int, epoch: Int) raises:
        self._host = Host(client, epoch)
        self._host._editor._policy._register(
            RELEASE, "Give the local palette worker the selected colors", True, _SCHEMA
        )

    def advance(mut self, *, now: Int) raises:
        self._host._advance(now)

    @no_inline
    def request(
        mut self, target: Int, paired: Bool, *, allow_release: Bool, now: Int
    ) raises -> Query:
        """Trusted UI entry point. The scheduler retains the handle."""
        self.advance(now=now)
        if (self._host._active != IDLE or self._host._editor.pending != NO_REQUEST
                or (target != LEFT_WING and target != RIGHT_WING)):
            return Query(String(IDLE), List[Int]())
        var wings = String(target)
        if paired:
            wings += String(",", RIGHT_WING if target == LEFT_WING else LEFT_WING)
        var args = String('{"wings":[', wings, "]}")
        if not self._host._editor._policy._authorize(
            RELEASE, CALLER_AGENT, args, allow_release
        ):
            return Query(String(IDLE), List[Int]())
        return self._host.start(target, paired, now=now)

    @no_inline
    def deliver(mut self, handle: String, rgb: Int, *, now: Int) raises -> Bool:
        """The scheduler supplies its saved handle. Only rgb comes from the worker."""
        return self._host.reply(handle, rgb, now=now)

    def show(mut self, *, now: Int) raises -> Review:
        self.advance(now=now)
        if self._host._owned == NO_REQUEST:
            raise Error("No worker result to review")
        ref editor = self._host._editor
        return Review(self._host._active, self._host._owned, editor.target, editor.paired,
                      editor.observed, editor.suggested)

    @no_inline
    def accept(mut self, shown: Review, *, now: Int) raises -> Int:
        """Only the trusted artist's Accept event calls this method."""
        self.advance(now=now)
        ref editor = self._host._editor
        if (self._host._owned == NO_REQUEST or self._host._owned != shown.request
                or self._host._active != shown.handle or editor.target != shown.target
                or editor.paired != shown.paired or editor.observed != shown.observed
                or editor.suggested != shown.suggested):
            return DENIED
        return self._host.review(shown.handle, True, now=now)

    def cancel(mut self, handle: String, *, now: Int) raises -> Bool:
        self.advance(now=now)
        return self._host.cancel(handle)
