# Replaying four events through Moxi

Keep the public `Event` and dispatcher unchanged. The locked compiler cannot
parse payload unions. The nightly can run this headless adapter, but it still
needs a full event at the dispatch boundary.

## Run from the repository root

With the locked environment active, run the baseline and existing contracts.

```sh
mojo run -I src experiments/event-replay/baseline.mojo
mojo run -I src tests/event_replay.mojo
mojo run -I src tests/input_routing.mojo
mojo run -I src tests/form.mojo
mojo run -I src tests/request_adapter.mojo
```

The standalone compiler comparison takes paths to existing installations with
`bin/mojo`, `lib/mojo` and `share/max` under each prefix. Omit `--nightly` to
probe just the lock. The JSON report includes commands, effective target, build,
exits, diagnostics and output. A successful probe means the result was recognized.
Check the individual feature statuses for support. Missing requested tools,
unexpected failures and wrong output fail the check.

```sh
python3 experiments/event-replay/compiler/probe.py \
  --locked "$LOCKED_PREFIX/bin/mojo" --nightly "$NIGHTLY_PREFIX/bin/mojo"
```

In a separate, activated nightly environment, run both paths on the same build.

```sh
mojo run -I src experiments/event-replay/baseline.mojo
mojo run -I src experiments/event-replay/typed.mojo
# Optional on Apple silicon macOS with clang
experiments/event-replay/measure.sh
```

## What the checks establish

The fixture gives the editor focus and starts a drag over the button. The
reference uses `App.dispatch` and delivers the current scoped request through
`complete_request` and `advance_tasks`. It rejects a superseded handle and checks
that a second drain delivers nothing. The expected input rows, including the
current handle, must serialize exactly as `events.json` from base `722bc0a7`.

A fresh app dispatches the decoded rows without scheduling the work again.
The baseline passes them through unchanged. The nightly adapter packs resize
and completion into a union with target and action on its envelope. It expands
the active fields over the recorded row to preserve inactive fields, including
signed zero and version 3 extensions. Separate blank-row tests catch missing
fields even if the original row would mask them. Other kinds pass through.
Repeated resize and an unknown kind cause no extra frame.

| Input code | Observed target / action | Change | Dirty region |
| --- | --- | --- | --- |
| Resize 4 | Root, no component delivery | 640.5 × 360.25 | Root |
| Composition 8 | Editor 2 / 101 | Marked かな🙂, selection 1..3, committed text empty | Root |
| Cancel 19 | Button 4 / 102 | Pointer 17 outside, capture and hover cleared | Button |
| Completion 15 | Editor 2 / 101 | Task 3, key 43, generation 2, scope 1, result ready | Root |

The tests compare normalized rows, callback order, focus, capture, selection,
state, dirty flags and rectangles. Each step renders through `TestRenderer`,
checks the editor and result commands and consumes invalidation. All four
frames produced four commands each. Focus stayed on the editor. Dropping the
scope in a temporary adapter copy failed the blank-row check with -1 versus 16.

## Local observations, December 22, 2026

Both compilers targeted `arm64-apple-darwin27.2.0`, CPU `apple-m4`.
Both built and executed a plain control with `-Werror`.

- Locked 1.1.0 (`8189361e`) exited 1 on separate enum and union declarations
  at line 1 with “expressions must not appear at file scope”. Matching was unreachable.
- Nightly 1.4.0.dev2026122109 (`a3f19d97`) ran both enum and payload cases.
  Removing the completion arm gave `'match' is not exhaustive; missing case for 'completion'`
  at the match, exit 0 by default and exit 1 with `-Werror`.
- Both baseline traces and the nightly adapter trace agreed exactly. The nightly
  warns about an existing redundant transfer in `column_view.mojo`. A separate
  attempt with `FormState` failed because `ord` in `text_boundary.mojo:17`
  can raise on that build. The fixture uses `TextInputState` and `TextInputControl`
  directly. No full-form compatibility claim follows.

| Nightly measurement | Original | Typed adapter |
| --- | ---: | ---: |
| Inline value size | 216 B | 88 B |
| Mean counted allocation calls per frame | 37 | 37 |
| Median batch mean dispatch time | 1,107 ns | 1,116 ns |

After one warmup batch, ten batches each alternated order across 500 pairs
of fresh four-event replays. Dispatch time includes conversion and excludes
setup, decoding and rendering. The median paired increase was 0.95% on a
shared machine. Treat this as a local observation. Expansion is deliberately
out of line to exercise the match. The smaller value coexists with the original
record and excludes any external string storage.

The optional script checks the emitted LLVM allocation signature before linking
a counter into its own executable. It counts calls to
`KGEN_CompilerRT_AlignedAlloc` from that executable's replay thread during
dispatch and render. It misses allocator activity internal to other libraries.
The script removes its intermediate files on exit.

This tests a replay adapter, leaving host translation, native windows, browser
mount/dispose/remount, Python components and other targets unverified.
