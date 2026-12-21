// Optional independent oracle for the ten-input AppKit probe. No native build.
'use strict'
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const Y = require('yjs')
const root = process.argv[2] || path.join(__dirname, 'fixture')
const read = file => fs.readFileSync(path.join(root, file), 'utf8')
const rows = read('observations.jsonl').trimEnd().split('\n').map(line => JSON.parse(line))
const seed = [1, 2, 3, 4, 5]
const phrase = 'sum of square'
assert.deepEqual(JSON.parse(read('session.json')), {
  version: 2, seed, viewport: [840, 600], evaluation: 'inline'
})
assert.equal(JSON.parse(read('events.json')).length, 10)
assert.deepEqual(rows.map(row => row.action), [0, 2, 4, 2, 1, 3, 2, 3, 6, 5])

const hex = bytes => Buffer.from(bytes).toString('hex')
const array = doc => doc.getArray('scratchpad')
const replica = id => {
  const doc = new Y.Doc({ gc: false })
  doc.clientID = id
  array(doc)
  return doc
}
const history = []
let host, peer
function deliver(doc, bytes, side, expected) {
  expected.push(['to_' + side, history.length, hex(bytes)])
  const note = event => expected.push([side + '_delta', history.length, JSON.stringify(event.changes.delta)])
  array(doc).observe(note)
  Y.applyUpdate(doc, bytes)
  array(doc).unobserve(note)
}
function synchronize(expected) {
  // Both messages are prepared before either delivery, even for equal vectors.
  const toPeer = Y.encodeStateAsUpdate(host, Y.encodeStateVector(peer))
  const toHost = Y.encodeStateAsUpdate(peer, Y.encodeStateVector(host))
  deliver(peer, toPeer, 'peer', expected)
  deliver(host, toHost, 'host', expected)
}
function write(doc, id, edit) {
  doc.clientID = id
  const updates = []
  const collect = bytes => updates.push(bytes)
  doc.on('update', collect)
  doc.transact(() => edit(array(doc)))
  doc.off('update', collect)
  assert.equal(updates.length, 1)
  history.push(updates[0])
}

const checked = new Set(['restore', 'commit', 'to_peer', 'to_host', 'peer_delta', 'host_delta', 'evaluated'])
for (const [step, row] of rows.entries()) {
  const expected = []
  if (step === 0 || step === 8) {
    host = replica(step ? 4 : 1)  // Avoid claiming the author ID during restore.
    peer = replica(step ? 5 : 2)
    if (!step) write(host, 1, a => a.insert(0, seed))
    else for (const bytes of history) Y.applyUpdate(host, bytes)
    expected.push(['restore', history.length, ''])
  } else if ([4, 7, 9].includes(step)) {
    if (step === 4) write(peer, 2, a => { a.delete(2, 1); a.insert(2, [7]) })
    if (step === 7) write(host, 3, a => a.push([phrase]))
    if (step === 9) write(host, 1, a => { a.delete(0, a.length); a.insert(0, seed) })
    expected.push(['commit', history.length, hex(history.at(-1))])
  }
  if (expected.length) synchronize(expected)
  const values = array(host).toArray()
  const numbers = values.slice(0, 5)
  const total = numbers.reduce((s, x) => s + x, 0)
  const squares = numbers.reduce((s, x) => s + x * x, 0)
  const metrics = [total, total / 5, squares / 5, Math.max(...numbers)]
  if (values.length === 6) metrics.push(squares)
  if (expected.length) expected.push(['evaluated', history.length, String(metrics[2])])
  assert.deepEqual(row.effects.filter(([kind]) => checked.has(kind)), expected, 'effects at input ' + step)
  assert.equal(row.snapshot.revision, history.length)
  assert.deepEqual(array(peer).toArray(), values)
  assert.deepEqual(row.snapshot.document, values)
  assert.deepEqual(row.snapshot.controls.filter(([id]) => id >= 50 && id <= 54)
    .map(([id, , text]) => [id, text]), metrics.map((value, i) => [50 + i, String(value)]))
}
console.log('PASS Yjs replay of 10 native inputs, 4 revisions, both replicas and visible results')
