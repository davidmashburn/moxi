# What survives a failed Share?

Run `bash experiments/ink_collab/live_crash.sh` with Mojo activated, a C11
compiler, SQLite and ymo at `../ymo` or `YMO_ROOT`. The script creates a
private temporary parent for each room and its sibling local logs. It
accepts no existing room. It removes the trial files on exit.

Artist 2 stays open. Artist 1 shares a blank drawing, then paints the left
wing teal while sharing. Live saves the private edit before publishing it.
The test C object enables ymo's own `YMO_FAULT_TEST` hook only for the
second append to `sender-1.db`. The writer exits with code 77 immediately
before or after SQLite COMMIT, before Mojo receives the append result.
The harness waits for that exit, then lets artist 2 poll before a new
artist 1 process opens the room. Directory markers order these steps.
All drawing traffic goes through the real journals.

| Exit point | Peer before restart | Explicit re-share | Right paint | Undo right |
| --- | --- | --- | --- | --- |
| Before COMMIT | #1 gold | #2 teal | #3 | #4 |
| After COMMIT | #2 teal | #3 same teal | #4 | #5 |

Both cases passed locally. Artist 2 saw sender heads 1 through 4 in
the first run and 2 through 5 in the second. Its private revision reached
3 in each run, one change for each paint and one for the undo.

The restarting process checks the saved teal item in the private log
before Live can merge its own mailbox. Both paths must reopen paused with
a fresh writer ID. Undo cannot roll back the previous process's edit.
An explicit re-share always consumes a publication number. In the second
case it must preserve the peer's full update bytes and private revision.
The trial checks the original left item identity through a new right paint
and undo, and verifies that the peer cannot undo received edits.

This checks process exit around one small SQLite transaction. It does
not simulate power loss, force a hot rollback journal, test UI error
handling or make the two logs atomic. A failed publication can already
be visible. Reopen paused, inspect the saved drawing and choose whether
to share it again.
