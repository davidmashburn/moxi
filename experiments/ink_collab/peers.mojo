"""Route trusted local Ink snapshots between two current session members."""

from ymo.binary import Buf, Reader
from replica import Replica


comptime MAX_FRAME = 64 * 1024
comptime LIMIT_ERROR = "Snapshot exceeds the trial frame limit"
comptime _INK = 0x494E4B
comptime _VERSION = 1


@fieldwise_init
struct Pair(ImplicitlyCopyable):
    """Host-selected route. A member persists across replica restarts."""

    var document: Int
    var session: Int
    var epoch: Int
    var member: Int
    var peer: Int

    def _check(self) raises:
        if self.document <= 0 or self.session <= 0 or self.epoch <= 0:
            raise Error("Expected a document and session revision")
        if self.member <= 0 or self.peer <= 0 or self.member == self.peer:
            raise Error("Expected two active members")

    def _write_header(self, mut frame: Buf, length: Int) raises:
        self._check()
        frame.write_varuint(_INK)
        frame.write_varuint(_VERSION)
        frame.write_varuint(self.document)
        frame.write_varuint(self.session)
        frame.write_varuint(self.epoch)
        frame.write_varuint(self.member)
        frame.write_varuint(self.peer)
        frame.write_varuint(length)

    def frame_size(self, length: Int) raises -> Int:
        var header = Buf()
        self._write_header(header, length)
        return len(header.data) + length

    def encode_if_fits(self, source: Replica) raises -> List[UInt8]:
        """Empty means over budget. All other errors still stop publication."""
        var update = source.update()
        var frame = Buf()
        self._write_header(frame, len(update))
        if len(frame.data) + len(update) > MAX_FRAME:
            return List[UInt8]()
        frame.write_bytes(update)
        return frame.as_list()

    def send(self, source: Replica) raises -> List[UInt8]:
        var result = self.encode_if_fits(source)
        if not result:
            raise Error(LIMIT_ERROR)
        return result^

    def deliver(
        self, mut target: Replica, mailbox_owner: Int, frame: List[UInt8]
    ) raises:
        # The host supplies the mailbox owner independently of the frame.
        # Neither this route check nor the length check authenticates bytes.
        self._check()
        if mailbox_owner != self.peer:
            raise Error("Mailbox owner is no longer a peer")
        if len(frame) > MAX_FRAME:
            raise Error("Oversized frame")
        var reader = Reader(frame)
        if reader.read_varuint() != _INK or reader.read_varuint() != _VERSION:
            raise Error("Unknown Ink frame")
        if reader.read_varuint() != self.document:
            raise Error("Wrong document")
        if reader.read_varuint() != self.session or reader.read_varuint() != self.epoch:
            raise Error("Wrong session or membership epoch")
        if reader.read_varuint() != mailbox_owner or reader.read_varuint() != self.member:
            raise Error("Wrong sender or recipient")
        var size = reader.read_varuint()
        if size == 0 or size != reader.remaining():
            raise Error("Expected exactly one complete update")
        target.receive(reader.read_bytes(size))
