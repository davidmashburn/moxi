# Can Yjs read and extend the shared stroke array?

Run `experiments/ink_collab/marks_oracle.sh` with the same Mojo and ymo setup
as [the Studio trial](marks.md). It uses Yjs 13.6.33 from `NODE_PATH` or the
local npm cache in a disposable directory. The install is offline and disables
package scripts.

Two Mojo writers (41 and 72) emit actual binary V1 updates. The JS reader
checks both arrival orders, a merged snapshot, Undo, a late duplicate,
Redo and an older Undo replayed after Redo. At each step it requires
`Uint8Array` entries in the expected order, decodes the little-endian header,
RGBA, point count and Float64 x/y/width triples with DataView, and compares
the bytes to an independently encoded frame.

JS writer 11 then appends a single-point mark with signed zero, fractional
width and RGBA `#7FFF00FF`. Only the delta goes to a fresh ymo client after
the Mojo Redo snapshot. The client retries the delta and old Undo, tries
local Undo with no history, projects three marks into Studio, compares all
three native frames and edits the tap locally. The final JS check reads the
unchanged replicated frames back from ymo. Point edits are outside the
replication model. No renderer, durable store or native app participates.

The run with Moxi `0a78427c`, ymo `6e3be01` and offline Yjs 13.6.33
passed. The 88-, 64- and 40-byte frames survived exactly, including
`00`, `7f`, `80` and `ff` color bytes and the sign bit of the tap's zero.
This covers the three synthetic opaque marks and schedules above.
