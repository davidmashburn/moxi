# Can a suspended Mojo task feed Moxi?

From the repository root, run the headless comparison in the locked environment.

```sh
pixi run --locked python experiments/async-adapter/check.py
```

The Python standard-library launcher builds one Mojo binary, compares the two
traces and enforces a ten-second process timeout. Both producers and the entire
event loop run in that binary. The test needs enough AsyncRT workers for two
gated children at once. It opens no native window.

## What the fixture checks

The deterministic driver holds replies locally. The native driver starts a
Mojo coroutine that awaits a child task. The child occupies a runtime worker
while it waits for a gate. It publishes a parked marker before the host can
release it. The host must dispatch a frame with that gate still closed.
The resumed parent writes one byte to an atomic mailbox. Only the host has
request handles or access to the app. It calls `App.complete_request`, then
checks component state before and after `App.tick`.

Seven jobs yield three request events in each replay.

- A replacement succeeds before the superseded job returns.
- A Moxi timer fires after two 125 ms virtual frames. The host reports
  `TASK_TIMED_OUT` and rejects subsequent success. A request's own scheduling
  delay would deliver success, so it is kept well beyond the test.
- Closing a scope suppresses both an already queued result and an in-flight one.
- The host closes a `TestWindow` and explicitly cancels its scope. Reopening
  with a fresh scope admits the new result and rejects the old one. Closing
  the test window alone does not invalidate requests.

## Limits

Keep this experimental. Mojo 1.1.0 (8189361e) ran nested `await` through
private `std.runtime._asyncrt`. The public `std.runtime` import did not
expose `create_task`. This is native coroutine execution with a worker-backed
child. It does not establish nonblocking I/O, native window wakeups or
transport cancellation. The paced test loop advances frames while waiting
for each scripted milestone. Frame counts vary and are not throughput data.

A trial reusing one group across waves hung after the last event. Another
with unused groups aborted during cleanup. This fixture reserves space up
front, starts one group per job and joins all started groups before freeing
the mailboxes. The launcher treats a shutdown hang as a failure, even when
all event assertions passed. No change to Moxi's public scheduler is needed.
