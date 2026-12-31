# Copy a verified Ink revision into a new session

Use this when an active [session](persistence.md) has accumulated many
[historical snapshots](journal-growth.md). Choose a new output directory
outside the source and use trusted local directories. From the repository
root in the Mojo environment, run the copy, then open the verified session.

```sh
bash experiments/ink_collab/checkpoint_session.sh copy current-session new-copy
bash experiments/ink_collab/run.sh native new-copy/session
```

Open the second path **only after the copy reports success** and the
`new-copy/COMPLETE` directory exists. A failed or interrupted copy may
already contain an openable, empty database. Leave incomplete copies aside
and retry with a new name. The window itself does not check the enclosing
directory. The command never prunes, replaces or redirects the source.

## What the copy guarantees

The source opens through the read-only persistence path, including the
fixture match and journal audit. If SQLite needs to roll back an
interrupted write, first [reopen the original in the window](persistence.md)
and close it after recovery. The copy command never performs that repair.

The command reserves the new container with exclusive directory creation
and writes one full snapshot under
`session/` with a new SQLite workspace identity. For an empty source it
advances the control generation so that even the initial state gets a row.

The command reopens the result and compares both re-encoded snapshots
byte for byte after normalizing the expected generation increment.
The two independent Yjs histories, shared wing versions, connection,
unresolved alternatives and request counters survive. Each reopen gets
fresh writer IDs and clears pending approvals, previews and local undo.
The next suggestion cannot reuse a handle reserved before the copy.

`revision.txt` records the source identity, sequence, prefix fingerprint
and destination identity at creation. The command checks the source
identity, head and prefix again before adding `COMPLETE`. The receipt and
marker describe the initial copy. They do not track later edits or provide
authentication or power-loss guarantees. Use exclusive access to the
output and keep the source path stable during the operation.

**This creates an independent branch.** The old window can still write
after the last check. If you intend to switch, stop editing the original
before copying and reopen the verified branch. Authority transfer would
require coordinated writer exclusion, crash-safe publication of the
current identity and rejection of old writers. The original retains its
entire history. A copy can still contain deleted data and will grow again.

## Trial

Run `bash experiments/ink_collab/checkpoint_session.sh test`. The script
builds a single low-priority executable and uses a private temporary
directory. It checks a blank session, divergent offline fills, expired
approval, a stale revision, an existing output, a merged alternative and
its restoration as a new edit. A separate 512-edit fixture checks the
source files byte for byte before and after copying. Only the test then
edits both disposable sessions and reopens them to compare colors, version
IDs, state vectors, counters, connection and common versions.

One run on an Apple M4 with Mojo 1.1.0, `-O1`, assertions enabled and
ymo `6e3be01` used the connected workload from the growth trial.

| Before the next edits | Journal rows | SQLite bytes | Latest payload bytes | Median next save |
| --- | ---: | ---: | ---: | ---: |
| Original | 513 | 2,260,992 | 7,318 | 16.06 ms |
| Verified copy | 1 | 24,576 | 4,768 | 1.34 ms |

The measurement times 16 further saves per session, original first,
excluding dispatch, reopen and drawing. It covers one warm run under
variable machine load. The copy retains the reopened state, whose CRDT
update encoding can be smaller than the live writer's encoding. The
large database reduction comes primarily from dropping earlier rows
**in the copy**. Keeping both sessions increases total disk use. SQLite
sizes exclude each directory's SVG, identity and receipt metadata.
