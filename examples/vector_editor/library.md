# App-local drawing library

Each drawing has its own recovery journal. A small manifest stores the library
selection. [MoxiDrawings](../../native/ios/MoxiDrawings.m) coordinates the picker,
drawing creation, SVG import and activation. [MoxiRecoveryLog](../../native/ios/MoxiRecoveryLog.m)
accepts an open session for replay. The [Foundation harness](../../tests/vector_ink_library.m)
isolates metadata and file handling from rendering.

The caller injects `Application Support/<bundle>/Ink Library` as the library root
and the existing sibling `Working Drawing.journal` as the legacy URL. The legacy
file is listed in place with identifier `legacy`, display name `Working Drawing`,
and its original inode. It is never moved or copied. Managed drawings use:

```text
Ink Library/
  .library.lock
  Selection.plist                 # version + selected identifier, <=4KiB
  Drawings/
    <lowercase UUID>/
      Document.plist              # version + display name, <=4KiB
      Drawing.journal
    .pending-<UUID>/              # private incomplete work; never listed
```

`refreshWithCompletion:` reads bounded metadata and stats journals without opening
or decoding them. A missing manifest selects legacy when present; otherwise it
returns a nil selected identifier, even if published managed drawings exist.
First launch without legacy returns an empty list, nil selection and no error.
The host can offer those existing drawings or New Drawing. Corrupt selection
metadata or an unavailable selected drawing returns a usable snapshot plus an
error and nil selection. It never silently selects another drawing or replaces
the bad metadata. Malformed per-document entries are omitted and reported while
other entries remain browsable. Each metadata file is capped at 4096 bytes;
overall listing memory grows with the number of documents, not stroke payload.
Entries also expose `journalBytes` and `modified` from the existing journal stat;
creation returns the same fields captured immediately before publication.
Refresh updates these picker snapshots after active edits without opening marks.

`createBlankNamed:completion:` creates a unique private stage, initializes and
syncs an empty native journal, writes and syncs metadata, syncs the stage, publishes
the complete directory with exclusive rename, and syncs `Drawings`. An existing
destination is never replaced, including an empty directory on an identifier
collision. It returns an unselected entry.
`createDrawingNamed:writer:completion:` adds a synchronous worker callback:

```objc
BOOL (^writer)(MoxiInkJournal *journal, NSError **error);
```

The editor validates its input and appends bounded records to this new journal.
Every append result must be checked. Returning NO for rejection/cancellation
removes only this operation's stage and preserves selection. Returning YES also
requires a clean native journal tail before publication. The callback must not
retain/close the handle or use it asynchronously; it owns semantic validation,
total journal size, bounded execution, generation/cancellation checks and free
space policy. The library worker is occupied until it returns. Only after a
complete published entry is returned should the host request activation. No
import overwrites or appends to the active drawing.

`activateIdentifier:allowReadOnly:completion:` validates the identifier/path,
opens and verifies one existing journal with native fixed scratch, retains its
exclusive lock, atomically replaces the selection manifest, and returns an
owning `MoxiInkLibrarySession`. `takeJournal` transfers its native handle exactly
once to the recovery worker; discarding an untaken session closes it. This is a
reservation through handoff, rather than a transient lock probe. Session `info`
and `readOnly` describe activation time. Header corruption, missing/empty files,
symlinks, busy locks, and pre-rename selection failures preserve prior selection.
A damaged record tail requires explicit read-only activation; the native writer
continues refusing appends and exposes only the verified prefix.

Metadata replacement uses an exclusive temporary file, complete checked writes,
file fsync, rename, and parent-directory fsync. A normal failure before rename
returns nil entry/session and leaves the previous published state intact. If a
directory sync fails after rename, an entry/session is returned together with
`MoxiInkLibraryDurabilityUncertain`; a session also records that selection state.
The new value is already visible. The host should report this and deliberately
adopt or release it, rather than create a duplicate or assume the old selection
remains current. Successful sync is subject to the filesystem/hardware durability
limits already documented for the native journal.

All filesystem work runs on one private serial queue. Callbacks use the supplied
serial completion queue. A nonblocking operation flock prevents concurrent
library instances publishing conflicting metadata. The app enables switching only once the
current journal is ready or read-only. On successful activation it installs the
new log and requests a reset of the portable workspace. Library selection remembers a committed choice,
not successful completion of the later Mojo replay/render. An interruption
during replay will reopen that selected journal on the next launch.

Measured on the shared Apple Silicon host, 2026-12-27 around 08:30 UTC, optimized
Foundation build. One independent generated fixture grew from 10k to 100k paths;
each path contains 3..17 distinct double-precision vertices. Five warm repeats
are means. The first activation is also from newly written, OS-cached data;
these are not cold-storage measurements. Timings exclude Mojo application,
geometry allocation, indexing, rendering, UI and actual display pacing.

| Paths / journal bytes | List first / warm | Recreate library + list | Activate first / warm | Native open warm |
| --- | ---: | ---: | ---: | ---: |
| 10,000 / 2,800,136 | 1.128 / 1.291 ms | 0.886 ms | 2.300 / 3.087 ms | 2.166 ms |
| 100,000 / 28,000,136 | 0.908 / 1.137 ms | 1.386 ms | 16.791 / 18.199 ms | 17.465 ms |

Process peak RSS was 10,141,696 then 10,240,000 bytes. Before/after sampled RSS
stayed near 10MB as payload grew 10x. Maximum allocated fixture-tree bytes were
28,106,752 (including all small test documents and abandoned interruption
stages); the previous-sized fixture was overwritten rather than duplicated.
Listing is independent of journal payload. Activation retains O(1) payload
memory, while verification time remains O(journal bytes), as shown by the native
open baseline. Native open uses fixed read-ahead, CRC tables and scan scratch.
The app's later live editable geometry still consumes its usual memory.

The optimized harness and an AddressSanitizer + UndefinedBehaviorSanitizer build
passed: first launch without legacy; in-place legacy migration with exact bytes
and inode preservation; independent new journals; session lock retention,
single transfer and discard; exclusive publication on an identifier collision;
switch/reopen with the old journal still open;
exact imported bytes/order; invalid identifiers/names; missing/empty/symlink/bad
header files; CRC/torn-tail read-only behavior; oversized/corrupt metadata;
missing selection targets; operation locks; deterministic ENOSPC during journal,
metadata and selection writes; native partial-append ENOSPC even with a mistaken
successful writer; manifest rename failure; post-rename sync uncertainty; and
process interruption during import, before/after document publication and
before/after selection replacement. Existing drawing bytes remain unchanged.
Production mode also compiles with strict warnings and passes Clang's static
analyzer without diagnostics. Reproduce with the commands
at the top of `tests/vector_ink_library.m`; append `--bench` for the two bounded
measurements. The harness has a 120s alarm and removes its own temporary tree.

Not verified: actual UIKit/Mojo switching or replay, devices, iOS SDK compilation,
OS memory pressure/OOM, physical low-space exhaustion, true power loss, remote or
coordinated file-provider storage, or malicious namespace changes. App-owned
local paths and cooperating writers are required. Existing-file stat followed by
the current native open assumes another actor does not unlink the file between
them; native open permits creation for its new-file API. No library operation
deletes a published document. An atomic existing-only journal open would close
that remaining external-mutation race if that threat becomes relevant.

Interrupted `.pending-*` directories and `.metadata-*` files are harmless and
ignored but can accumulate. Automatic pruning, renaming/deleting drawings,
library export, user-visible import progress, file protection/backup policy and
payload migration are intentionally outside this prototype. A later cleanup
policy should verify ownership and absence of active imports before removal.
The next adoption checks are real pending-save/new-drawing/back switching,
resize during replay, relaunch into each selection, interrupted import and
read-only recovery. Those checks would change the current moderate integration
confidence; the isolated native tests do not establish app behavior.
