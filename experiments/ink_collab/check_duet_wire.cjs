// A fresh reader per full V1 send or exact peer baseline. Inspect bytes before receiver GC can erase evidence.
const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { join } = require('node:path')
const Y = require('yjs')
assert.equal(require('yjs/package.json').version, '13.6.33')
const [RAW, REBUILD, MIRROR, DIFF] = [0, 1, 2, 3]
const writers = [11, 22]
const [BASE, OWN, PEER, TAP, LONG] = [10, 20, 30, 99, 91]

// Independently construct the exact native archive bytes, including all pressure widths.
function mark(client, x) {
  const n = x === LONG ? 1024 : 1
  const bytes = Buffer.alloc(16 + 24 * n)
  bytes.writeUInt32LE(bytes.length, 0)
  bytes.writeUInt32LE(1, 4)
  bytes.writeUInt32LE(client === writers[0] ? 0x087f81ff : 0x8054cdff, 8)
  bytes.writeUInt32LE(n, 12)
  for (let i = 0; i < n; ++i) {
    bytes.writeDoubleLE(x, 16 + 24 * i)
    bytes.writeDoubleLE((7 + i % 300) / 2, 24 + 24 * i)
    bytes.writeDoubleLE(5, 32 + 24 * i)
  }
  return bytes
}

function read(name) {
  return Uint8Array.from(readFileSync(join(process.argv[2], name)))
}

function snapshot(doc, name) {
  assert.equal(doc.store.pendingStructs, null, name)
  assert.equal(doc.store.pendingDs, null, name)
  const array = doc.getArray('ink.strokes')
  const live = array.toArray().map((value, index) => {
    const { client, clock } = Y.createRelativePositionFromTypeIndex(array, index).item
    const x = Buffer.from(value).readDoubleLE(16)
    assert.ok(mark(client, x).equals(value), name)
    return [client, clock, x]
  })
  const vector = Y.decodeStateVector(Y.encodeStateVector(doc))
  const deleted = Y.decodeUpdate(Y.encodeStateAsUpdate(doc)).ds.clients
  return { live, vector, deleted }
}

function checkDiff(author, i, name, bytes, payloads, expected) {
  const base = read(`${author}-${MIRROR}-${i ^ 1}.bin`)
  const receiver = new Y.Doc({ gc: false })
  const reference = new Y.Doc({ gc: false })
  for (const doc of [receiver, reference]) {
    doc.getArray('ink.strokes')
    Y.applyUpdate(doc, base)
  }
  // Only transmit live items absent from this particular receiving peer.
  const { vector } = snapshot(receiver, name)
  const missing = expected.filter(([client, clock]) => clock >= (vector.get(client) || 0))
  assert.deepEqual(payloads.sort(), missing.sort(), name)
  Y.applyUpdate(reference, read(`${author}-${MIRROR}-${i}.bin`))
  const merged = snapshot(reference, name)
  for (let pass = 1; pass <= 2; ++pass) {
    Y.applyUpdate(receiver, bytes)
    assert.deepEqual(snapshot(receiver, name), merged, `${name} pass ${pass}`)
  }
  receiver.destroy()
  reference.destroy()
}

function trial(author, mode) {
  const a = writers[author], b = writers[1 - author]
  // Redo creates new items. The two offline branches sort by their writer IDs.
  const base = [a, 0, BASE], own = [a, 1, OWN], peer = [b, 0, PEER]
  const restored = [b, 1, PEER], tap = [a, 4, TAP], line = [a, 5, LONG]
  const both = (other, ...extra) => a < b
    ? [base, own, ...extra, other] : [base, other, own, ...extra]
  const solo = [base, own], merged = both(peer), pair = both(restored)
  const short = both(restored, tap), full = both(restored, tap, line)
  // Each side encodes *before* receiving the other's change for that exchange.
  const mine = [[base], solo, merged, merged, solo, short, full, short, pair, pair]
  const theirs = [[], [base, peer], merged, solo, pair, pair, short, full, short, pair]
  const snapshots = []
  let hidden = 0, deleted = 0
  for (let i = 0; i < 20; ++i) {
    const name = `${author}-${mode}-${i}.bin`
    const bytes = read(name)
    const { structs, ds } = Y.decodeUpdate(bytes)
    const removed = ({ client, clock }) => (ds.clients.get(client) || [])
      .some(d => d.clock <= clock && clock < d.clock + d.len)
    const payloads = []
    for (const s of structs) {
      assert.ok(s instanceof Y.Item, name)
      if (s.content instanceof Y.ContentDeleted) {
        for (let j = 0; j < s.length; ++j)
          assert.ok(removed({ client: s.id.client, clock: s.id.clock + j }), name)
        continue
      }
      assert.ok(s.content instanceof Y.ContentBinary, name)
      const { client, clock } = s.id
      const x = client === a ? [BASE, OWN, TAP, LONG, TAP, LONG][clock]
        : client === b ? [PEER, PEER][clock] : undefined
      assert.ok(x !== undefined, name)
      assert.ok(mark(client, x).equals(s.content.getContent()[0]), name)
      if ((x === TAP && i < 10) || (x === LONG && i < 12)) ++hidden
      if (removed(s.id)) ++deleted
      payloads.push([client, clock, x])
    }
    if (i === 2 + author) {
      const offer = mode === RAW ? [BASE, OWN, TAP, LONG] : mode === DIFF ? [OWN] : [BASE, OWN]
      assert.deepEqual(payloads.map(item => item[2]), offer, name)
      assert.ok(removed({ client: a, clock: 2 }) && removed({ client: a, clock: 3 }), name)
    }
    const expected = (i % 2 === author ? mine : theirs)[i >> 1]
    if (mode === DIFF) {
      checkDiff(author, i, name, bytes, payloads, expected)
      continue
    }
    const doc = new Y.Doc({ gc: false })
    doc.getArray('ink.strokes')
    Y.applyUpdate(doc, bytes)
    const state = snapshot(doc, name)
    assert.deepEqual(state.live, expected, name)
    assert.deepEqual(state.deleted, ds.clients, name)
    snapshots.push(state)
    doc.destroy()
  }
  assert.deepEqual([hidden, deleted], mode === RAW ? [9, 30] : [0, 0])
  console.log('author', author, 'mode', mode, 'pre-Redo payloads', hidden, 'deleted binary', deleted)
  return snapshots
}

for (const author of [0, 1]) {
  const control = trial(author, RAW)
  for (const mode of [REBUILD, MIRROR]) assert.deepEqual(trial(author, mode), control)
  trial(author, DIFF)
}
console.log('PASS Yjs 13.6.33 checked 120 full sends and 40 deltas twice against full merges, order, IDs, geometry, clocks and deletions')
