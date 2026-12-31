# Editable SVG export

Call `export_moths(workspace, svg, directory)` from the `export_moths` module.
Pass the current workspace, the source moth fixture text and the path of a
**new** directory under an existing, trusted parent. Success means Ink
reopened both `a.svg` and `b.svg` and their stored text matched each projection.
A and B each get a standalone drawing, even when their content is identical.

Export reads only the two committed wing colors from each replica. It neither
connects the peers nor resolves pending suggestions. The files contain Ink's
plain SVG serialization of the editable drawing. They omit collaboration
history, conflicts and private review state. Reopening one starts with the
artwork alone. Use session persistence to resume collaboration.

## Failure behavior

Both projections finish before any filesystem change. Directory creation
reserves the destination in one operation. An existing file or directory,
including a previous export, blocks the entire attempt. Missing parent
directories are errors. No code deletes or replaces existing exports.

Use a trusted local directory and give the exporter exclusive access to the
new folder while writing. The tested Mojo file API rejects exclusive `x`
and `wx` modes. Directory creation arbitrates competing exports to the same
name, but another process tampering with the contents of a newly created
folder is outside this contract. Publication of the pair is not atomic.
An I/O failure can leave an incomplete directory. Inspect it and retry
with a new name.

## Reproduce

From the repository root with Mojo active and ymo checked out next to Moxi,
run this in a subshell.

```sh
(
  set -eu
  work=$(mktemp -d)
  trap 'rm -rf -- "$work"' EXIT
  mojo build -O1 -D ASSERT=all -I src -I ../ymo -I experiments/ink_collab \
    experiments/ink_collab/export_test.mojo -o "$work/test"
  "$work/test" "$work/data"
)
```

## Observed result

The standalone test passed on macOS arm64. All six files measured 6,789
bytes. Offline, A reopened with teal and gold wings and B with gold and
violet. After sync, both files were byte-identical with teal and violet
wings. A pending coral suggestion stayed pending. Pinning and previewing coral in A produced the same two SVGs as before preview and left both replicated updates intact. Each directory contained
exactly two files, and each file matched Ink's plain reserialization byte
for byte. The offline export preserved both encoded replica updates.

Repainting the two reopened wings gold reproduced the original canonical
19-path drawing in every case. This checks editable geometry and unaffected
paint through Ink's SVG round trip. It allows normalization such as converting
arcs to cubics. Retrying the offline directory after sync preserved both old
files. Existing files, empty directories, missing parents, empty and NUL
paths, and malformed source SVG were rejected. The trial did not simulate
disk exhaustion, concurrent tampering or a crash during the write.
