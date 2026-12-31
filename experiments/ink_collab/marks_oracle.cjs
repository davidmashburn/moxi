// Run in marks_oracle.sh's disposable directory.
const assert = require('node:assert/strict')
const { execFileSync } = require('node:child_process')
const { readFileSync, writeFileSync } = require('node:fs')
const Y = require('yjs')
assert.equal(require('yjs/package.json').version, '13.6.33')

const root = 'ink.strokes'
const first = { rgba: 0xff007fff, points: [[-4.25, 8, 6], [32, 32, 10], [55.125, 31.5, 14]] }
const second = { rgba: 0x0080ffff, points: [[32, 4, 7.5], [32, 57.5, 2.25]] }
const tap = { rgba: 0x7fff00ff, points: [[-0, 300.125, 0.5625]] }

// Independent little-endian implementation of archive.mojo's v1 stroke frame.
function frame({ rgba, points }) {
  const bytes = new Uint8Array(16 + 24 * points.length)
  const view = new DataView(bytes.buffer)
  view.setUint32(0, bytes.length, true)
  view.setUint16(4, 1, true)
  view.setUint16(6, 0, true)
  view.setUint32(8, rgba, true)
  view.setUint32(12, points.length, true)
  points.flat().forEach((v, i) => view.setFloat64(16 + i * 8, v, true))
  return bytes
}

function inspect(bytes, expected) {
  assert.ok(bytes instanceof Uint8Array)
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength)
  assert.equal(view.getUint32(0, true), bytes.byteLength)
  assert.equal(view.getUint16(4, true), 1)
  assert.equal(view.getUint16(6, true), 0)
  assert.equal(view.getUint32(8, true), expected.rgba)
  const n = view.getUint32(12, true)
  assert.equal(n, expected.points.length)
  for (let i = 0; i < n; ++i) {
    const point = [0, 8, 16].map(off => view.getFloat64(16 + i * 24 + off, true))
    assert.deepEqual(point, expected.points[i])
  }
  assert.deepEqual(bytes, frame(expected))
}

function apply(doc, name, expected) {
  Y.applyUpdate(doc, Uint8Array.from(readFileSync(name + '.bin')))
  const items = doc.getArray(root).toArray()
  assert.equal(items.length, expected.length, name)
  items.forEach((bytes, i) => inspect(bytes, expected[i]))
}

execFileSync('./marks', ['export'], { stdio: 'inherit' })
const pair = [first, second]
const a = new Y.Doc()
const b = new Y.Doc()
apply(a, 'a', [first])
apply(b, 'b', [second])
apply(a, 'b', pair)
apply(b, 'a', pair)
apply(new Y.Doc(), 'merged', pair)
apply(a, 'undo', [second])
apply(a, 'a', [second])
apply(a, 'redo', pair)
apply(a, 'undo', pair)
apply(new Y.Doc(), 'redo', pair)

a.clientID = 11
const before = Y.encodeStateVector(a)
a.getArray(root).push([frame(tap)])
const delta = Y.encodeStateAsUpdate(a, before)
writeFileSync('tap.bin', delta)
execFileSync('./marks', ['resume'], { stdio: 'inherit' })
apply(new Y.Doc(), 'roundtrip', [...pair, tap])
apply(a, 'roundtrip', [...pair, tap])
console.log('PASS Yjs 13.6.33 binary strokes, XY/width/RGBA, merge, Undo/Redo and JS → Studio → JS')
