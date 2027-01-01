"""Two local artists, one drawing layer, private one-stroke reflections."""

from moxi import (
    CALLER_AGENT, CALLER_SYSTEM, CALLER_UI, CAPABILITY_OK, SIDE_EFFECT_LOCAL,
    CapabilityBus, CapabilityDescriptor, CapabilityInvocation,
)
from moxi_vector.archive import decode_mark, encode_mark
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Mark, Studio
from ymo.any import any_bytes_data
from ymo.doc import can_undo as has_undo, can_redo as has_redo, get_item, relative_from_index
from marks import Strokes


comptime FIRST = 0
comptime SECOND = 1
comptime SYNC = 1
comptime UNDO = 2
comptime REDO = 3
comptime REFLECT = 4
comptime ACCEPT = 5
comptime DISMISS = 6
comptime SIDE = 400
comptime TEAL = 0x087F81FF
comptime VIOLET = 0x8054CDFF
comptime CORAL = 0xED6258FF

comptime DRAW = "duet.draw"
comptime READ = "duet.read-own-stroke"
comptime PROPOSE = "duet.propose"
comptime APPLY = "duet.apply"
comptime BACK = "duet.undo"
comptime FORWARD = "duet.redo"
comptime LINK = "duet.link"
comptime SAVE = "duet.save"
comptime EXCHANGE = "duet.exchange"


def _color(artist: Int) -> UInt32:
    return UInt32(TEAL if artist == FIRST else VIOLET)


def _valid(stroke: Mark, artist: Int) -> Bool:
    if stroke.color != _color(artist) or stroke.layer != 0 or stroke.hidden or stroke.filled:
        return False
    if stroke.curve != -1 or stroke.placement != -1 or not (1 <= len(stroke.points) <= 1024):
        return False
    for p in stroke.points:
        if not (p.x >= 0 and p.x <= SIDE and p.y >= 0 and p.y <= SIDE
                and p.width > 0 and p.width <= SIDE):
            return False
    return True


def _reflect(source: Mark) -> Mark:
    # The local script gets one stroke. No document, bus, identity or history.
    var points = List[InkVertex]()
    for p in source.points:
        points.append(InkVertex(SIDE - p.x, p.y, p.width))
    return Mark(points^, UInt32(CORAL))


struct _Artist(Movable):
    var strokes: Strokes
    var ticket: Int
    var clock: Int
    var preview: List[UInt8]

    def __init__(out self, client: Int) raises:
        self.strokes = Strokes(client)
        self.ticket = 0
        self.clock = -1
        self.preview = List[UInt8]()

    def clear(mut self):
        self.ticket = 0
        self.clock = -1
        self.preview = List[UInt8]()

    def current(self) raises -> Bool:
        ref doc = self.strokes._doc
        return self.ticket > 0 and not get_item(doc, doc.store.client_id, self.clock).deleted


struct Duet(Movable):
    var linked: Bool
    var status: String
    var _artists: List[_Artist]
    var _bus: CapabilityBus
    var _serial: Int

    def __init__(out self) raises:
        self.linked = False
        self.status = "Save SVG keeps an editable picture without Undo history. Save before closing."
        self._artists = [_Artist(11), _Artist(22)]
        self._serial = 0
        self._bus = CapabilityBus()
        self._register(SAVE, "Save this page as editable Ink SVG")
        self._register(DRAW, "Draw a stroke")
        self._register(READ, "Release one of my strokes to the local script")
        self._register(PROPOSE, "Suggest a reflection privately", False)
        self._register(APPLY, "Add this reflection to my drawing")
        self._register(BACK, "Undo my last stroke")
        self._register(FORWARD, "Redo my stroke")
        self._register(LINK, "Link these two drawings until paused")
        self._register(EXCHANGE, "Exchange updates while linked", False)

    @no_inline
    def _register(mut self, name: String, description: String, approval: Bool = True) raises:
        if not self._bus.register(CapabilityDescriptor(
            name, description, SIDE_EFFECT_LOCAL, requires_approval=approval
        )):
            raise Error(String("Cannot register ", name))

    def set_enabled(mut self, name: String, enabled: Bool) raises:
        if not self._bus.set_enabled(name, enabled):
            raise Error("Unknown drawing action")
        if not enabled:
            if name == LINK or name == EXCHANGE:
                self.linked = False
            if name == READ or name == PROPOSE or name == APPLY:
                for i in range(2):
                    self._artists[i].clear()

    @no_inline
    def _allow(
        mut self, name: String, artist: Int, caller: Int, gesture: Bool,
        clock: Int = -1, ticket: Int = 0,
    ) -> Bool:
        self._serial += 1
        var args = String('{"artist":', artist, ',"clock":', clock, ',"ticket":', ticket, "}")
        var request = CapabilityInvocation(String("duet-", self._serial), name, caller, args)
        if gesture:
            request.set_approval(self._bus.issue_approval(request, "duet-ui"))
        var result = self._bus.authorize(request)
        self._bus.clear_approval()
        if result.status != CAPABILITY_OK or result.replayed:
            self.status = "Permission denied."
            return False
        return True

    def approve_save(mut self, artist: Int) -> Bool:
        return artist in [FIRST, SECOND] and self._allow(SAVE, artist, CALLER_UI, True)

    def revision(self, artist: Int) -> Int:
        return self._artists[artist].strokes.revision

    def ticket(self, artist: Int) -> Int:
        return self._artists[artist].ticket

    def can_undo(self, artist: Int) -> Bool:
        return has_undo(self._artists[artist].strokes._doc)

    def can_redo(self, artist: Int) -> Bool:
        return has_redo(self._artists[artist].strokes._doc)

    @no_inline
    def picture(self, artist: Int) raises -> Studio:
        return self._artists[artist].strokes.project(Studio())

    def preview(self, artist: Int) raises -> Mark:
        return decode_mark(self._artists[artist].preview)

    @no_inline
    def _exchange(mut self) raises:
        if not self.linked:
            return
        if not self._allow(EXCHANGE, -1, CALLER_SYSTEM, False):
            self.linked = False
            return
        var left = self._artists[FIRST].strokes.update()
        var right = self._artists[SECOND].strokes.update()
        self._artists[FIRST].strokes.receive(right)
        self._artists[SECOND].strokes.receive(left)

    @no_inline
    def draw(mut self, artist: Int, var stroke: Mark) raises:
        if artist != FIRST and artist != SECOND or not _valid(stroke, artist):
            self.status = "Cannot draw this stroke."
            return
        if self._allow(DRAW, artist, CALLER_UI, True):
            self._artists[artist].strokes.append(stroke)
            self.status = "Stroke added."
            self._exchange()

    @no_inline
    def _suggest(mut self, artist: Int) raises:
        var entries = self._artists[artist].strokes._doc.array_slice()
        var author = self._artists[artist].strokes._doc.store.client_id
        for i in range(len(entries) - 1, -1, -1):
            var item = relative_from_index(self._artists[artist].strokes._doc, i)
            if not item.has_item or item.item_client != author:
                continue
            var source = decode_mark(any_bytes_data(entries[i].value))
            if source.color != _color(artist):
                continue
            var clock = item.item_clock
            if not self._allow(READ, artist, CALLER_AGENT, True, clock):
                return
            var proposed = _reflect(source)
            if not self._allow(PROPOSE, artist, CALLER_AGENT, False, clock):
                return
            self._artists[artist].clock = clock
            self._artists[artist].ticket = self._serial
            self._artists[artist].preview = encode_mark(proposed)
            self.status = "Private preview. Accept to add the coral stroke."
            return
        self.status = "Draw your own stroke first."

    @no_inline
    def act(mut self, artist: Int, action: Int, ticket: Int) raises:
        if artist != FIRST and artist != SECOND:
            return
        if action == SYNC:
            if self.linked:
                self.linked = False
                self.status = "Paused. New strokes stay on each side."
            elif self._allow(LINK, artist, CALLER_UI, True):
                self.linked = True
                self.status = "Linked. Both artists can keep drawing."
                self._exchange()
        elif action == REFLECT:
            self._suggest(artist)
        elif action == UNDO and self.can_undo(artist):
            if self._allow(BACK, artist, CALLER_UI, True):
                self._artists[artist].strokes.undo()
                self._artists[artist].clear()
                self.status = "Stroke undone."
                self._exchange()
        elif action == REDO and self.can_redo(artist):
            if self._allow(FORWARD, artist, CALLER_UI, True):
                self._artists[artist].strokes.redo()
                self.status = "Stroke restored."
                self._exchange()
        elif action == ACCEPT or action == DISMISS:
            if ticket <= 0 or ticket != self.ticket(artist):
                self.status = "Preview changed. Check the current drawing."
                return
            if action == DISMISS:
                self._artists[artist].clear()
                self.status = "Preview dismissed."
                return
            if not self._artists[artist].current():
                self._artists[artist].clear()
                self.status = "Original stroke removed. Preview expired."
                return
            var clock = self._artists[artist].clock
            if self._allow(APPLY, artist, CALLER_UI, True, clock, ticket):
                var stroke = self.preview(artist)
                self._artists[artist].strokes.append(stroke)
                self._artists[artist].clear()
                self.status = "Reflection added."
                self._exchange()
