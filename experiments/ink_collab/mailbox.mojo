"""Full public snapshots between two trusted members on one local filesystem."""

from std.os import mkdir
from ymo.binary import MAX_SAFE_INTEGER, bytes_equal
from ymo.journal import Journal, Request
from ymo.lifecycle import new_guid
from peers import Pair, LIMIT_ERROR
from replica import Replica


comptime _BASE = "/base.svg"
comptime _MARKER = "/ink-room-v1"
comptime _BINDING = "L:ink:mailbox:v1"
comptime _EPOCH = 1


def _file(path: String, member: Int) -> String:
    return String(path, "/sender-", member, ".db")


def _marker(first: Int, second: Int) -> String:
    # The terminator prevents a partial write from naming a different journal.
    return String(first, " ", second, " ready")


@no_inline
def create_room(path: String, svg: String) raises:
    if not path or "\0" in path or not svg:
        raise Error("Expected a new local room and a base drawing")
    mkdir(path)
    var first = Journal(_file(path, 1))
    var second = Journal(_file(path, 2))
    if first.identity() == second.identity() or first.head() or second.head():
        raise Error("Expected two distinct empty mailboxes")
    with open(path + _BASE, "w") as file:
        file.write(svg)
    with open(path + _BASE, "r") as file:
        if file.read() != svg:
            raise Error("Incomplete room drawing")
    var marker = _marker(first.identity(), second.identity())
    with open(path + _MARKER, "w") as file:
        file.write(marker)
    with open(path + _MARKER, "r") as file:
        if file.read() != marker:
            raise Error("Incomplete room marker")


def _deliver(db: Journal, seq: Int, route: Pair, mut target: Replica) raises:
    _ = db._binding(route.peer, seq, _BINDING)
    route.deliver(target, route.peer, db.read(seq, route.peer))


struct Mailbox(Movable):
    var published: Int
    var received: Int
    var _outbox: String
    var _inbox: String
    var _mine: Int
    var _other: Int
    var _route: Pair
    var _prefix: Int
    var _restored: Bool
    var _read_only: Bool

    @no_inline
    def __init__(out self, path: String, svg: String, member: Int, *, read_only: Bool = False) raises:
        if not path or "\0" in path or not svg or (member != 1 and member != 2):
            raise Error("Expected a local room and member 1 or 2")
        var marker: String
        with open(path + _MARKER, "r") as file:
            marker = file.read()
        var parts = marker.split(" ")
        if len(parts) != 3:
            raise Error("Missing room identities")
        var first = Int(String(parts[0]))
        var second = Int(String(parts[1]))
        if (first <= 0 or second <= 0 or first == second
                or marker != _marker(first, second)):
            raise Error("Invalid room identities")
        with open(path + _BASE, "r") as file:
            if file.read() != svg:
                raise Error("Room belongs to a different drawing")
        var peer = 3 - member
        self._outbox = _file(path, member)
        self._inbox = _file(path, peer)
        self._mine = first if member == 1 else second
        self._other = second if member == 1 else first
        # Pair encodes JS-safe integers. SQLite still checks the full IDs.
        self._route = Pair(1 + first % MAX_SAFE_INTEGER,
                           1 + second % MAX_SAFE_INTEGER, _EPOCH, member, peer)
        var owner = Journal(self._outbox, expected=self._mine, read_only=read_only)
        self.published = owner.head()
        self._prefix = owner.prefix(self.published)
        # An interrupted peer write must not block an offline opening.
        # Validate its journal identity on the first read in poll().
        self.received = 0
        self._restored = False
        self._read_only = read_only

    def _check(self, db: Journal) raises:
        if db.head() != self.published or db.prefix(self.published) != self._prefix:
            raise Error("Another writer changed this mailbox. Reopen the room.")

    @no_inline
    def restore_own(mut self, mut target: Replica) raises:
        if self._restored:
            raise Error("Mailbox already restored")
        var db = Journal(self._outbox, expected=self._mine, read_only=self._read_only)
        self._check(db)
        if self.published:
            var route = self._route
            route.member = self._route.peer
            route.peer = self._route.member
            _deliver(db, self.published, route, target)
        self._restored = True

    @no_inline
    def publish(mut self, source: Replica) raises:
        if not self.publish_if_fits(source):
            raise Error(LIMIT_ERROR)

    @no_inline
    def publish_if_fits(mut self, source: Replica) raises -> Bool:
        if self._read_only:
            raise Error("Cannot publish from a read-only mailbox")
        if self.published and not self._restored:
            raise Error("Restore the last publication before editing")
        var frame = self._route.encode_if_fits(source)
        if not frame:
            return False
        var db = Journal(self._outbox, expected=self._mine)
        self._check(db)
        # The locked append rechecks the base. Different random bodies prevent
        # two processes racing for a sequence from sharing its receipt.
        var member = self._route.member
        var req = Request(member, member, self.published + 1, new_guid())
        var seq = db._append(req, self.published, frame, _BINDING)
        if seq != self.published + 1 or not bytes_equal(frame, db.read(seq, member)):
            raise Error("Could not verify published snapshot")
        self._prefix = db.prefix(seq)
        self.published = seq
        self._restored = True
        return True

    @no_inline
    def poll(mut self, mut target: Replica) raises -> Bool:
        var db = Journal(self._inbox, expected=self._other, read_only=True)
        var seq = db.head()
        if seq < self.received:
            raise Error("Peer mailbox moved backwards")
        if seq == self.received:
            return False
        _deliver(db, seq, self._route, target)
        self.received = seq
        return True
