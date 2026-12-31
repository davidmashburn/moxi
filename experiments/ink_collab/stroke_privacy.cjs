// Inspect every actual V1 snapshot before applying it. Receiver GC could mask leaks.
const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const Y = require('yjs')
assert.equal(require('yjs/package.json').version, '13.6.33')
const root = 'ink.strokes'
const [base, left, right, hidden] = [10, 20, 30, 99]
const sorted = xs => xs.slice().sort((a, b) => a - b)

function tag(bytes) {
  assert.ok(bytes instanceof Uint8Array)
  const v = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength)
  assert.equal(v.byteLength, 40)
  assert.equal(v.getUint32(0, true), 40)
  assert.equal(v.getUint32(4, true), 1)
  assert.equal(v.getUint32(12, true), 1)
  const x = v.getFloat64(16, true)
  assert.equal(v.getUint32(8, true), (0xa10000ff | (x << 8)) >>> 0)
  assert.equal(v.getFloat64(24, true), 25.5)
  assert.equal(v.getFloat64(32, true), 7)
  return x
}

function trial(id, gc) {
  const prefix = id + (gc ? '-gc-' : '-raw-')
  const read = name => Uint8Array.from(readFileSync(prefix + name))
  const anchor = Y.decodeRelativePosition(read('anchor'))
  const order = id === 41 ? [base, left, right] : [base, right, left]
  const expected = {
    base: [base], offer: [base, left], other: [base, right], merged: order,
    'undo-a': [base, right], 'redo-a': order, 'undo-b': [base, left], 'redo-b': order, final: order
  }
  const frames = {}
  const snapshots = []
  for (const [name, visible] of Object.entries(expected)) {
    const bytes = frames[name] = read(name)
    const { structs, ds } = Y.decodeUpdate(bytes)
    const tags = structs.flatMap(s => s.content.getContent().map(tag))
    if (gc) assert.deepEqual(sorted(tags), sorted(visible), prefix + name)
    const deleted = ds.clients.get(id) || []
    if (name === 'offer') {
      assert.deepEqual(tags, gc ? [base, left] : [base, left, hidden])
      assert.deepEqual(deleted.map(d => [d.clock, d.len]), [[2, 1]])
      console.log(prefix + name, 'raw X coordinates', tags, 'deleted', id, 'clock 2')
    }
    const doc = new Y.Doc({ gc: false })
    const array = doc.getArray(root)
    Y.applyUpdate(doc, bytes)
    assert.deepEqual(array.toArray().map(tag), visible)
    const index = name === 'base' || name === 'other'
      ? null : Y.createAbsolutePositionFromRelativePosition(anchor, doc).index
    snapshots.push([index, [...Y.decodeStateVector(Y.encodeStateVector(doc))], ds.clients])
  }
  const returning = new Y.Doc({ gc: false })
  const array = returning.getArray(root)
  for (const name of ['base', 'other', 'offer', 'offer', 'undo-a', 'merged', 'redo-a',
                      'undo-b', 'redo-b', 'final', 'offer']) {
    Y.applyUpdate(returning, frames[name])
  }
  assert.deepEqual(array.toArray().map(tag), order)
  const index = Y.createAbsolutePositionFromRelativePosition(anchor, returning).index
  assert.equal(index, snapshots.at(-1)[0])
  console.log(prefix + 'anchor', snapshots[3][0], '→', index, 'after redo, order', order)
  return snapshots
}
for (const id of [41, 72]) assert.deepEqual(trial(id, false), trial(id, true))
console.log('PASS Yjs 13.6.33 checked 36 V1 snapshots and two returning-peer schedules per writer order')
