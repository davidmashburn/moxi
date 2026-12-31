# Reopening an Ink collaboration session

Pass a new local directory path to `Persistence` to create a session.
Pass that same path again to reopen it. An empty path keeps the window
in memory and creates no session files. Existing files and unmarked
directories are rejected, including empty directories. Only use trusted
local session data. Keep the directory together when moving it.

## Host integration

```mojo
from persistence import Persistence

var store = Persistence(path, svg)
var app = store.restore()
# After dispatching a change and before drawing its result:
store.save(app)
```

Use one adapter per window and restore once. On save failure, stop
publishing changes and reopen the session. A failed save can mean another
window committed first. An interrupted reply can also leave the new state
on disk. Do not automatically replay the last button press.

Compile ymo's existing `native/journal.c` with a C11 compiler and link
the object and SQLite with `-Xlinker journal.o -Xlinker -lsqlite3`. Build
the ordinary host without the test-only `YMO_FAULT_TEST` flag.

## What survives

One SQLite transaction stores both independent Yjs V1 snapshots, the
connection state, each wing's last common version and any unresolved
alternative, including which artist can restore it. A disconnected pair
stays disconnected. Reconnecting still distinguishes a single edit from
a conflict. A pending review expires. Its request number remains reserved
so that a delayed approval cannot target the next suggestion. The new
window starts with fresh replica IDs and empty undo histories. Reopening
an active conflict still permits a new, undoable restore.

The session keeps the exact base drawing in `base.svg`. Opening it with a
different fixture fails before rendering or exporting. Keep SQLite side
files with the database after a crash. If SQLite wrote uncommitted pages
to disk, it needs write access to roll them back from `ink.db-journal`.
Open the session in the interactive window first to recover the last
committed state. Never remove the rollback journal manually.

Export and [checkpoint copy](checkpoint-session.md) use
`restore(existing_only=True)` to read the source. They leave an interrupted
transaction untouched and can fail until the window recovers it.

The versioned marker `ink-moth-v1.id` pins the identity of `ink.db`.
The window opens an existing database with that identity and without
permission to create or initialize a missing or unrelated database.
The adapter validates the journal and latest record binding on open.
Each changed snapshot checks the opened revision and its history
fingerprint. The journal checks the revision again under its write lock.
Two competing writes use different request bodies so they cannot silently
share a receipt. An unchanged snapshot, such as a preview toggle, skips
both the write and the revision check. A stale window can still preview
old colors. Use a single writer and reopen to see another window's changes.

This experiment uses private ymo journal methods for a single moth
document format. It retains full snapshots in an append-only log and
does synchronous work on save. History can grow quickly. A deleted color
can remain in older snapshots. There is no encryption, file authentication,
general-purpose SVG import, or merge between competing windows. A failure
during initial directory creation can leave an incomplete directory that
the adapter refuses to adopt.

## Verification

Run `bash experiments/ink_collab/persistence.sh` from the repository root
in the Mojo environment. Set `YMO_ROOT` if ymo is outside `../ymo`.
The script uses Python 3 with SQLite to force uncommitted pages to disk
in a disposable session, then exits before commit. The read-only path
must refuse the hot rollback journal without changing either file.
Interactive restore must recover the previous offline state, followed by
a successful read-only reopen, edit and save. The script also checks
missing and unrelated databases, stale writers, and real process
exits immediately before and after SQLite commit. The expected recovery
states are the previous offline pair and the new connected pair with an
unresolved color choice, respectively.
