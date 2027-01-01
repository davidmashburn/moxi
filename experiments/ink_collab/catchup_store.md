# Keep the last complete drawing readable

Publish the three chunks of one immutable update in a single SQLite
transaction. Resolve the newest generation and read its chunks in one
query. With a commit per chunk, a writer exit left the newest generation
with only 32,768 of 73,818 bytes. The previous rows still existed, but a
reader asking for the latest drawing got an incomplete update.

Run `experiments/ink_collab/catchup_store.sh` with Python 3 and the
[offline Yjs fixture](catchup.md). A temporary copy passes both real
filtered updates to Python, then reads the recovered bytes back into Yjs.
SQLite rejected the whole update under a 65,536-byte BLOB limit. Each
generation fit in three rows of 32,780, 32,780 and 8,294 bytes with headers.

- With WAL and full synchronization, an independent reader saw the previous
  generation after every uncommitted insert. Exiting the writer after one,
  two or all three inserts left the previous drawing intact on reopen.
- After commit, the writer exited before acknowledging success. A reader
  holding an earlier snapshot still saw generation 1. Its next transaction
  saw generation 2. Exact retries of both generations left six rows.
  Replacing the middle chunk under the same generation was rejected.
- Both recovered updates matched the originals byte for byte. A peer added
  stroke 55 offline while the sender replaced 20 with 40. Both application
  orders produced strokes 10, 30, 40 and 55, equal clocks and deletion ranges.

This exercises process exit on a trusted local filesystem, with one writer
and complete updates available before each transaction. It does not test
power loss, persist the peer’s private edits across a restart, authenticate
chunks, reclaim history or change Live’s mailbox or its single-frame limit.
