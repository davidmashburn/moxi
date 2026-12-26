# V13 · Pulse instrument

Build a five-node instrument around the checked-in Signal Playground pulse WAV. From the repository root, run with Python 3.9+ and open the loopback address printed by the server.

```sh
PYTHONPATH=python python3 examples/visual-instrument/app.py
```

Select an output and input, then press **Connect**. Wire WAV source → Low-pass → Block RMS and fan Block RMS out to Trace and Recorder. The selects support Tab and letter navigation. **Load wired example** installs those four connections. For a filter bypass, wire WAV source directly to Block RMS. Each input accepts one upstream output. Sample streams and block features have distinct contracts.

**Record** retains one run. Adjust the low-pass coefficient and choose **Preview** (or press P with focus on a button) to compare the traces. Select a probe and scrub the block index to read the last sample, filter memory, or RMS and its logical timestamp. Escape discards the preview and restores the recorded controls. Record again to accept an edit, or **Undo record** to restore the preceding run and wiring. **Save recorded run** downloads its patch, coefficient, timing, and all 32 observation rows. Reloading the page reconnects to the same single instrument. Stopping the server clears its memory.

On a new page, wait for the controls to appear. They start from the displayed preview or recording with the standard rate and fault off. A rejected edit stays available for correction. Back can resume that same page, including its rejected edit, or load a new page from the instrument. If the initial view fails, reload to reconnect.

## Execution and failure

The source reads the first 1,024 signed little-endian mono PCM samples from the existing synthetic capture at 44,100 Hz. Every run starts with filter memory zero. For each sample the filter adds α × (sample − memory) to its memory. State carries across 32-sample blocks. Block RMS reduces the selected upstream samples to one normalized amplitude. Block end time comes from the sample count. Browser redraws and wire inspection consume the last completed result without advancing the source clock.

Select 22,050 Hz to reject a rate mismatch before processing. Attempt WAV source → Recorder to reject a sample-to-feature wire without changing the patch. Select **Fail block 7** to interrupt RMS after seven successful blocks. The executor publishes only complete runs. Clear the fault and retry from sample zero. The preceding recording stays available throughout.

A headless consumer may call `Instrument.load_source(wav_bytes, name)` or POST the
bytes as `audio/wav` to `/source.wav`. Imported files must be complete RIFF/WAVE,
44,100 Hz, mono signed PCM16, with 1–4,096 whole 32-sample blocks and a container
at most 1 MiB. The default still reads the original first 1,024 samples. Each run
retains its own source name, rate and observations; filter state starts at zero
and carries across every block. Unsupported, ambiguous or truncated files leave
the prior source, preview and completed recording intact. A successful source
load clears the preview and retains completed recordings. Unequal trace lengths
retain their own time coordinates and the probe follows the displayed block count.

## Reproducible check

From the repository root, with Node 18+, Chrome and a locally available Puppeteer Core:

```sh
node examples/visual-instrument/check.cjs
```

Set `NODE_PATH` to the directory containing an existing `puppeteer-core` installation if needed, `CHROME` for a nonstandard Chrome executable, or `PYTHON` to select Python. The check starts a fresh server on a loopback port, drives a fresh headless Chrome profile and shuts both down. An optional output directory captures seven PNGs.

The check constructs the patch with the keyboard, records, probes block 31, compares button/P/script previews, rejects a scripted write, cancels an edit, rejects a rate and a wire, injects a processing failure, recovers, undoes, reloads and exercises the bypass at mobile width. Tab and Enter activate **Save recorded run** after the first recording, the coefficient edit, undo and reload. At each step, the check verifies that Chrome saves `pulse-recording.json` and that its bytes match the recording endpoint. The script adapter shares the preview operation with the panel and has a preview-only caller policy. Both routes are available to local clients. The preview restriction belongs to the script adapter, and the panel route accepts edits. The replay also keeps an idle connection open while fetching the view. This covers the V13 consumer portion of I20. The dedicated cohort scenario lives in the application-operations example.

The run covers a recorded synthetic source and a bounded fixed node palette. Independent authors constructing and diagnosing an instrument, assistive technology, physical acquisition, wall-clock scheduling, audio output, and other browser/platform combinations remain unverified. General-purpose node creation, cyclic feedback, and device integration are outside this slice.

The offline slideshow shows seven states captured in headless Chrome. Its manifest records the tested revision, fixture, viewport, actions and expected observations. The automated check verifies that the failed attempt preserves the endpoint JSON and that undo and reload restore the original download. OS save dialogs and human or physical trials were skipped. [Slideshow](evidence/v13-visual-instrument/index.html) · [Manifest](evidence/v13-visual-instrument/manifest.json)

To validate the committed captures from the repository root, run `python3 scripts/demo_slideshows.py examples/visual-instrument/evidence --check`.
