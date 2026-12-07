# Declarative workspace trials

Implementation base [2f0417f](https://github.com/davidmashburn/moxi/commit/2f0417f4e1b5ff18a593378f5ea322c07ba38d02) on experiment/declarative-groups. Planned December 7, 2026. The baseline compiles external recipes ahead of time and checks input delivery through HandlerHost. These trials compare authoring and identity choices before adopting a public API.

1. Load and replace a call-shaped toolbar recipe in one running app. Verify rename, shortcut continuity, reorder, action replacement, stale input rejection, and recovery from an invalid edit while preserving the last usable view.
2. Exercise a master–detail workspace at wide and narrow widths. Move an active editor between presentations and duplicate it. Check text, focus, selection, and marked text across transitions. Record the lifetime policy and its limits.
3. Give a reusable component named toolbar, detail, and empty slots. Add a second toolbar action and replace the empty state from saved data alone. Specify defaults and how unknown or repeated slots fail.
4. Lower a bounded keyed Marko loop of editable drafts to Moxi. Exercise reorder, removal, and delayed edits against current owners. Identify the supported subset.
5. Prepare independent blocks and call-data authoring trials for a dirty-draft warning and a per-draft revert action. Verify the starting fixtures and acceptance checks, offer the trial to a human without implementation hints, and report participation separately from automated feasibility.

Keep the work experimental. Verify through actual authoring or rendering entry points, retain repeatable checks and relevant visual evidence, and distinguish headless from native or browser observations. Record unresolved behavior beside the implementation. Production rollout and adoption decisions are outside this trial.
