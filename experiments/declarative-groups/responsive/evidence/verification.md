# Responsive workspace verification

Slice 2 of planning commit `5f1c353` is implemented as a real Moxi workspace with
an experimental presentation adapter. Confidence is high for the bounded paths
below: checks use production event dispatch and retained editor state, and the
native comparison uses actual AppKit callbacks and field editing. A physical
input-method test, different platform behavior, or a changed native backend
could change the IME conclusion.

## Tested environment

- Captured on 2026-12-07, final native run approximately 20:18 UTC.
- macOS 27.2.1 (26B131), arm64, Mojo 1.1.0 (`8189361e`), pinned Pixi environment.
- Native AppKit content sizes 1040 × 610 and 480 × 610 points, backing scale 2.
  There is no browser or local URL: this is a native window and headless Moxi
  application. Atlas and Beacon are synthetic in-memory documents; no account.
- Final checks ran in the experiment checkout at
  `731a9647ba4fb8608059029cfcb3e50bf7d5b1f8` with the responsive files present
  as an uncommitted change.
- [Source hashes](source-sha256.txt) identify the exact tested experiment and
  native backend. `check-native.sh` compiles the current native source directly,
  with warnings treated as errors. The interactive runner's build-only check
  links the checkout's existing native object; its hash is also recorded.

## Commands and outcomes

All three commands ran from the repository root with the pinned environment.

```sh
capture_dir=$(mktemp -d)
bash experiments/declarative-groups/responsive/check.sh "$capture_dir"
bash experiments/declarative-groups/responsive/check-native.sh "$capture_dir"
bash experiments/declarative-groups/responsive/run.sh --build-only
```

All exited 0. Shell syntax checks also passed. The native links warned that the
Mojo archive targets macOS 27.2 while the link target is 27.0; the checks ran on
27.2.1. Full outputs are [headless.log](headless.log), [native.log](native.log),
and [build.log](build.log). Build temporaries were removed.

The SVG and PNG files here come from the capture directory. Omitting the
directory runs the same assertions and skips writing images. The logs omit
the machine-specific temporary archive path.

## Production Moxi event paths

The headless check creates `App(ResponsiveWorkspace())`, builds real
`HandlerHost` declarations, and dispatches actual `FocusEvent`, `KeyEvent`,
`TextInputEvent`, `CompositionEvent`, and addressed `ActionEvent` values. It
checks runtime state and layout after every relevant transition. These are
programmatic event inputs, not physical keyboard or mouse automation.

| Scenario and steps | Expected result | Observed result | Outcome and evidence |
| --- | --- | --- | --- |
| At 1040 × 610, select all in the primary editor, insert `alpha beta`, select `alpha` with Shift+Right, and begin marked text `かな`. Resize to 480 × 610. | Wide panes do not overlap; narrow detail uses the available width. Same editor ID, focus, text, selection, and composition range. | All assertions held; narrow editor width exceeded 350 points. | PASS; [wide](wide.svg), [narrow detail](narrow-detail.svg), headless log. |
| Restore wide width and invoke Move editor during composition. | Primary reparented into master pane with the same lifetime and transient state. | Primary bounds moved left; same focused ID, selected `alpha`, marked `かな`. | PASS; [moved and duplicated](moved-and-duplicated.svg). |
| Add a duplicate, then focus it and edit its selected prefix. | New ID and fresh transient state; shared model text; composition belongs to the focused editor. | Duplicate began without selection or composition. Focusing it cleared primary composition. Committing `BETA` produced `BETA beta` in both editors and cleared the primary's stale selection. | PASS; headless log and code assertions. |
| Queue input for the duplicate, remove it while focused, then remount it. | Removed lifetime cannot receive delayed input; remount has a new ID. | Focus fell back to Switch pane. Delayed input was rejected; remount received a different ID and text stayed unchanged. | PASS; headless log and code assertions. |
| Select `BETA ` in primary, mark `かな`, queue text, resize narrow, and switch to draft list. Show detail again. | Hidden declaration retains its editor state, loses input focus, and rejects hidden delivery. Showing it does not steal focus. | Same primary ID, selection, and headless marked text survived; focus became Switch pane. The presentation gate rejected queued hidden input. Show kept navigation focus. | PASS; [narrow master](narrow-master.svg). |
| Focus primary again and commit `仮名`; switch to Beacon and back to Atlas. | Commit replaces selection and clears composition. Draft strings survive; keyed editor lifetimes retire on document changes. | Atlas became `仮名beta`. Old packet was rejected. Beacon and returning Atlas received fresh editor IDs; Atlas text remained. | PASS; headless log and code assertions. |

The SVGs are generated through `app.paint()` and `scene_from_paint`. That scene
conversion preserves text and placement but does not reproduce the full native
control styling or marked-text selection. State assertions establish the
behavior; these SVGs establish geometry and content ordering.

## Actual native paths and the renderer comparison

The native probe includes the repository's current `native/macos_window.m`.
It focuses controls through `MoxiAccessibilityElement.setAccessibilityFocused`,
presses controls with `accessibilityPerformPress`, changes the real window's
content size, and drains the resulting native queue through `App.dispatch`.
It calls the actual `NSTextView` field editor's selection, marked-text, and
committed-text methods. Screenshots cache the actual native canvas, not a
separately drawn reconstruction.

| Scenario and steps | Expected result | Observed result | Outcome and evidence |
| --- | --- | --- | --- |
| Focus primary through AX, select UTF-16 range (1, 4), resize from 1040 to 480 points. | Same semantic editor and native field retain focus and selection through a geometry change. | Same Moxi ID and native field pointer; selection remained (1, 4). | PASS in both modes; [native wide](native-wide.png), [native narrow](native-narrow-detail.png). |
| Return wide, press Move editor through AX; establish native marked text and press Move again. | Reparenting same semantic editor preserves selection and active native marked text. | Selection, focus and marked-text assertions held. | PASS in both modes; [native moved](native-moved.png), native log. |
| Resize narrow while the native field has marked text. | Geometry change keeps marked text in the same editor. | AppKit `hasMarkedText` stayed 1; the model still held the uncommitted original draft. | PASS in both modes; [native marked text](native-marked.png). |
| Add duplicate and focus it through AX using plain `MacOSRenderer`. | Distinct Moxi editor should have its own transient editing session. | Moxi duplicate ID was distinct and its composition string was empty, but the shared native field still had the previous editor's marked text. | LIMIT, baseline identity leak reproduced; [baseline duplicate](native-duplicate.png), native log. |
| Repeat with existing `moxi_window_text_editor_key(app.focus_id())` hook called before rendering. | Same-ID movement keeps the native edit; changing semantic ID ends the prior marked session. | Resize and Move retained marked text. Duplicate focus changed native `hasMarkedText` to 0 and displayed the clean shared model string. | PASS for bounded comparison; [keyed duplicate](keyed-native-duplicate.png), native log. |
| Switch narrow detail to master and back. | Focus falls to a visible control; the hidden native field cannot keep receiving input. | Moxi focus became Switch pane (ID 2); native field was not first responder. Showing detail kept Switch pane focused. | PASS in both modes; [native master](native-narrow-master.png), [keyed native master](keyed-native-narrow-master.png). |
| Refocus primary and call actual native `insertText` with `Native: committed text.` replacing the field content. Drain the native queue. | Committed value reaches the model and second presentation. | Model and duplicate editor both became `Native: committed text.`. | PASS in both modes; native log and code assertions. |

The comparison uses a hook already called by `NativeFrameRenderer`; it adds no
shared-core change. `run.sh` deliberately retains the plain-renderer baseline.
The evidence supports binding the native editing session to semantic identity
before treating duplicate editors as independent. It does not establish that
all renderers already do so. Native field selection and marked text are also
separate from Moxi's headless editor state; retaining one is not proof of
retaining the other.

## Visual inspection and remaining limits

The wide, moved, narrow detail, marked text, duplicate, keyed duplicate, and
narrow master PNGs were inspected. The wide panes are adjacent; narrow detail
and draft list occupy the available pane. A clipped footer found in the first
capture was corrected before regenerating the final evidence. The moved editor
becomes a narrower single-line field and clips long text within its bounds.

Not verified: physical keyboard composition, input-method switching and
candidate UI, physical toolbar clicks during composition, Linux or browser
renderers, widths below 480 points, heights below 610 points, fast interleaved
OS input, restart/disk persistence, or a general memory budget for retained
hidden editors. The full repository test suite was not run for this bounded
experiment. The interactive runner was built; the native checks exercised the
same component rather than a manual free-form interactive session. No claim is
made that headless retained marked text restores an OS IME session after hiding.
