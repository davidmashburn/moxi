# 19 Days Ideas

## Native Moxi editor

On macOS, run `pixi run mindmap-19-days` from the repository root. This opens the existing Mojo/AppKit mind map editor with the 44-topic document and its colored branch theme. The toolbar, text editor, navigation, selection, history and drag operations use the native application controller.

Click a topic to select it. Double-click its label to edit in place, including on branches with children. Left and Right travel toward the parent or children according to the branch side. Up and Down visit visible siblings, then continue into the adjacent branch on the same side. For example, Down from Freeplane reaches Online/Connected. Shift+Arrow extends along the topics you visit and reverses a step when you go back. Shift-click selects a contiguous range in visible outline order from the click anchor. Command-click toggles individual topics for a noncontiguous selection. Command plus an arrow reorders or changes the level of the selected branches. Space folds a branch, F2 edits its label, Tab adds a child, and Return adds a sibling. Escape cancels a provisional edit. Drag a label onto another topic to reparent it. Command+Z undoes the move.

Click **Open** in the toolbar or press ⌘O to choose a native map. Opened maps use the branch theme. Maps with the reference hierarchy reuse its authored positions, and other hierarchies use automatic layout. The demo opens a working copy. Save As writes an editable native document. To open your saved tree with this presentation after building, run `dist/moxi-mindmap --document /path/to/saved.moxi --theme examples/19-days/19-days.theme`. F2 edits the label at its current position. Typing resizes the topic and adjusts connected branches while the camera stays in place. Return commits, Shift+Return inserts a line break, and Escape restores the original label and geometry. Structural edits use compact automatic layout.

To change the original fixture, edit `map.json` and `renderer-style.json`. From this directory regenerate both native inputs:

```sh
python3 export_native.py > 19-days.moxi
python3 export_theme.py > 19-days.theme
```

Run `pixi run mindmap-19-days-replay` for the native input replay and captures. See [the experiment log](EXPERIMENTS.md) for observations and coverage.

## HTML comparison version

Open [the standalone map](evidence/19-days.html) in a browser. Click a label to select it. Double-click a branch or press Space to fold and unfold it. Up and Down step through visible topics. Folding preserves the original positions of the other branches.

From the repository root, run the editable example with Python 3.

```sh
python3 examples/19-days/renderer.py
```

Open http://127.0.0.1:8019 and refresh after edits. [map.json](map.json) contains the 44 labels, parent IDs, branch colors and measured positions on the 650 × 302 canvas. Keep parents before children. For a longer label, adjust its underline endpoints and neighboring positions. [renderer-style.json](renderer-style.json) controls fonts, stroke weight, root fill and oval geometry. The renderer constructs Moxi Python Scene commands and presents them through an SVG browser adapter.

Regenerate the portable outputs from this directory.

```sh
python3 renderer.py --html evidence/19-days.html
python3 export_freeplane.py > evidence/19-days.mm
python3 export_native.py > /tmp/19-days.moxi
```

The Freeplane and native Moxi exports carry the tree and branch sides. Freeplane lays out the imported document. The native theme and browser version retain the measured positions.

## Verification

Tested December 10, 2026 on macOS, checkout dedf1d07 plus this example, Chrome 158.0.8127.109. Run the same browser input with installed Chrome and Playwright using `uv run --no-project --with playwright python replay.py /tmp/19-days-grabs` from this directory.

| Input | Expected and observed |
| --- | --- |
| Open at 650 × 302, scale 1 | All 44 topics visible. [Final capture](evidence/map.png) |
| Click calendaring, then blank space | Focus reached the topic and selection survived the miss. |
| Double-click calendaring, then Space | Seven descendants disappeared and returned. [Folded capture](evidence/folded.png) |
| Down to Online/Connected, Enter twice | Focus moved to the nested branch. Three children disappeared and returned. |
| Reload at 360 px wide, double-click emacs | Canvas scaled to 360 px. The single child disappeared. |

The [supplied still](evidence/reference.png) establishes label text, placement, colors and visible connections. Comparing the [first capture](evidence/baseline.png) with it revealed that the top and bottom connectors met the root too far inward. Moving the attachment points toward the tips and enlarging the root label reduced exact differing pixels from 16,775 to 16,579 out of 196,300. Mean absolute RGB channel error fell from 5.56 to 5.28 on a 0–255 scale. Fine strokes, glyph rasterization and connector curves still differ. The original font and Freeplane version are unknown.

Freeplane 1.13.3 was installed and launched with the generated map. On retry, the generated file opened after an unknown-program notice. At 100% zoom Freeplane showed the root and nine folded branches. Its menus assigned Space to folding and Enter to creating a sibling. The HTML comparison accepts Enter to fold. In the native editor Return creates a sibling. A subsequent [live Freeplane capture](evidence/freeplane-expanded.jpg) shows Task Tracking selected and expanded with four outgoing child branches. The Space replay returned noWindowsAvailable and the follow-up capture timed out. The expanded state is directly verified. Which gesture produced it remains unverified. The native Moxi codec separately decoded and validated the export as 44 topics rooted at “19 Days Ideas”. Those first checks covered Chrome and the native codec. Subsequent native editor checks are recorded in the experiment log.
