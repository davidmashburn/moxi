"""Opt-in, single-writer Ink sessions. Only open trusted local directories."""

from std.os import mkdir
from std.os.path import exists
from ymo.any import _read_string, _write_string
from ymo.binary import Buf, Reader, bytes_equal
from ymo.journal import Journal, Request
from ymo.lifecycle import new_client_id, new_guid
from replica import LEFT_WING, RIGHT_WING
from session import Editor
from workspace import Workspace, Choice


comptime _STREAM = 1
comptime _FORMAT = "L:ink-collab:moth:upper-wings:v1"
comptime _MARKER = "/ink-moth-v1.id"
comptime _DATABASE = "/ink.db"
comptime _BASE = "/base.svg"


def _flag(mut reader: Reader) raises -> Bool:
    var bit = reader.read_byte()
    if bit > 1:
        raise Error("Invalid Ink session flag")
    return bit == 1


def _write_choice(mut buf: Buf, choice: Choice) raises:
    _write_string(buf, choice.base)
    buf.write_byte(Int(choice.available))
    if choice.available:
        _write_string(buf, choice.winner)
        buf.write_varuint(choice.rgb)
        buf.write_byte(Int(choice.by_a))


def _read_choice(mut reader: Reader) raises -> Choice:
    var choice = Choice()
    choice.base = _read_string(reader)
    choice.available = _flag(reader)
    if choice.available:
        choice.winner = _read_string(reader)
        choice.rgb = reader.read_varuint()
        choice.by_a = _flag(reader)
        if not choice.winner or choice.winner != choice.base or choice.rgb > 0xFFFFFF:
            raise Error("Invalid Ink alternative")
    return choice^


def _write_editor(mut buf: Buf, editor: Editor) raises:
    # Reserve issued handles across restarts without restoring any authority.
    buf.write_varuint(editor._next)
    var data = editor.replica.update()
    buf.write_varuint(len(data))
    buf.write_bytes(data)


@no_inline
def _snapshot(app: Workspace) raises -> List[UInt8]:
    var buf = Buf()
    buf.write_byte(Int(app.connected))
    buf.write_varuint(app.generation)
    _write_choice(buf, app.left)
    _write_choice(buf, app.right)
    _write_editor(buf, app.a)
    _write_editor(buf, app.b)
    return buf.as_list()


@no_inline
def _read_editor(mut reader: Reader, mut editor: Editor) raises:
    editor._next = reader.read_varuint()
    if editor._next == 0:
        raise Error("Missing Ink request counter")
    var size = reader.read_varuint()
    editor.replica.receive(reader.read_bytes(size))


@no_inline
def _resume(data: List[UInt8]) raises -> Workspace:
    var reader = Reader(data)
    var app = Workspace()
    app.connected = _flag(reader)
    app.generation = reader.read_varuint() + 1
    app.left = _read_choice(reader)
    app.right = _read_choice(reader)
    var first = new_client_id()
    var second = new_client_id()
    while first <= 2:
        first = new_client_id()
    while second <= 2 or second == first:
        second = new_client_id()
    app.a = Editor(first)
    app.b = Editor(second)
    _read_editor(reader, app.a)
    _read_editor(reader, app.b)
    if reader.remaining():
        raise Error("Unexpected trailing Ink data")
    for client in [first, second]:
        if (app.a.replica._doc.store.state(client)
                or app.b.replica._doc.store.state(client)):
            raise Error("Writer ID collision. Reopen the session.")
    if app.connected:
        for wing in [LEFT_WING, RIGHT_WING]:
            if (app.a.replica.version(wing) != app.b.replica.version(wing)
                    or app.a.replica.color(wing) != app.b.replica.color(wing)):
                raise Error("Connected Ink copies disagree")
    app.status = ("Both artists edited the same wing." if app.choosing()
                  else "Session reopened. Undo history starts here.")
    return app^


struct Persistence:
    """One instance per window. Restore once before saving any UI change."""

    var _path: String
    var _identity: Int
    var _seq: Int
    var _prefix: Int
    var _base: String
    var _last: List[UInt8]

    def __init__(out self, path: String, base: String) raises:
        if "\0" in path:
            raise Error("Invalid Ink session path")
        self._path = path
        self._base = base
        self._last = List[UInt8]()
        self._identity = 0
        self._seq = -1
        self._prefix = 0

    @no_inline
    def restore(mut self, *, existing_only: Bool = False) raises -> Workspace:
        if self._seq != -1:
            raise Error("Ink session is already open")
        if not self._path:
            if existing_only:
                raise Error("An existing session is required")
            self._seq = 0
            return Workspace()
        var marker = self._path + _MARKER
        var path = self._path + _DATABASE
        if not existing_only and not exists(self._path):
            # Exclusive directory creation. Never initialize an existing file
            # or adopt another application's empty database.
            mkdir(self._path)
            var created = Journal(path)
            self._identity = created.identity()
            with open(self._path + _BASE, "w") as output:
                output.write(self._base)
            with open(marker, "w") as output:
                output.write(String(self._identity))
        else:
            with open(marker, "r") as source:
                self._identity = Int(source.read())
            if self._identity <= 0:
                raise Error("Invalid Ink session identity")
        with open(self._path + _BASE, "r") as source:
            if source.read() != self._base:
                raise Error("Ink session belongs to a different base drawing")
        # SQLite needs a writable connection to roll back a hot journal.
        # The pinned positive identity disables creation and initialization.
        # Export and checkpoint readers leave recovery to the window.
        var db = Journal(path, expected=self._identity, read_only=existing_only)
        db.audit()
        var seq = db.head()
        var app = Workspace()
        if seq:
            _ = db._binding(_STREAM, seq, _FORMAT)
            app = _resume(db.read(seq, _STREAM))
        self._prefix = db.prefix(seq)
        self._seq = seq
        self._last = _snapshot(app)
        return app^

    def check_current(self) raises:
        """Recheck even when the in-memory drawing itself has not changed."""
        if not self._path or self._seq < 0:
            raise Error("Expected a restored Ink session")
        var db = Journal(self._path + _DATABASE, expected=self._identity, read_only=True)
        if db.head() != self._seq or db.prefix(self._seq) != self._prefix:
            raise Error("Ink session changed in another window. Reopen it.")

    @no_inline
    def save(mut self, app: Workspace) raises:
        if not self._path:
            return
        if self._seq < 0:
            raise Error("Restore the Ink session before saving")
        var snapshot = _snapshot(app)
        if bytes_equal(snapshot, self._last):
            return
        var db = Journal(self._path + _DATABASE, expected=self._identity)
        if db.head() != self._seq or db.prefix(self._seq) != self._prefix:
            raise Error("Ink session changed in another window. Reopen it.")
        # The journal rechecks this base under the SQLite write lock.
        # Distinct nonces keep competing writers from sharing a receipt.
        var request = Request(_STREAM, 1, self._seq + 1, new_guid())
        var seq = db._append(request, self._seq, snapshot, _FORMAT)
        if seq != self._seq + 1 or not bytes_equal(snapshot, db.read(seq, _STREAM)):
            raise Error("Could not verify saved Ink session")
        self._prefix = db.prefix(seq)
        self._seq = seq
        self._last = snapshot^
