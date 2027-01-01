// Run in the trusted relay fixture directory. Each input is a checked full update.
// Writer clocks must be unique across openings. This does not handle writer forks.
const assert = require('node:assert/strict')
const {readFileSync} = require('node:fs')
const Y = require('yjs')
assert.equal(require('yjs/package.json').version, '13.6.33')

function reopen(names) {
  const doc = new Y.Doc()
  const strokes = doc.getArray('ink.strokes')
  for (const name of names) Y.applyUpdate(doc, readFileSync(name + '.bin'))
  assert.equal(doc.store.pendingStructs, null)
  assert.equal(doc.store.pendingDs, null)
  const order = strokes.toArray().map((_, index) => {
    const {client, clock} = Y.createRelativePositionFromTypeIndex(strokes, index).item
    return client + ':' + clock
  })
  const clocks = Y.decodeStateVector(Y.encodeStateVector(doc))
  const deleted = Y.decodeUpdate(Y.encodeStateAsUpdate(doc)).ds.clients
  return {order, clocks, deleted}
}

// Re-encoding the integrated document normalizes adjacent deletion intervals.
function covers(next, prior) {
  for (const [writer, clock] of prior.clocks)
    if ((next.clocks.get(writer) ?? 0) < clock) return false
  for (const [writer, spans] of prior.deleted) {
    const actual = next.deleted.get(writer) ?? []
    for (const span of spans)
      if (!actual.some(r => r.clock <= span.clock && r.clock+r.len >= span.clock+span.len))
        return false
  }
  return true
}

let heads = []
function publish(name, expected) {
  const next = reopen([name])
  const old = heads.map(h => reopen([h]))
  if (!old.some(h => covers(h, next))) {
    heads = old.every(h => covers(next, h)) ? [name] : [...heads, name]
  }
  assert.deepEqual(heads, expected)
  const result = reopen(heads)
  assert.deepEqual(result, reopen([...heads].reverse()))
  return result
}

const both = ['11:0', '11:1', '11:2', '22:0']
const naive = reopen(['b0'])
assert.deepEqual(naive.order, ['22:0'])
publish('a0', ['a0'])
const pair = publish('b0', ['a0', 'b0'])
assert.deepEqual(pair.order, both)
assert.ok(!covers(naive, pair))
console.log('Latest alone', naive.order, 'retaining independent heads', pair.order)

const merged = publish('b1', ['b1'])
assert.deepEqual(merged.order, [...both, '42:0'])
const parallel = publish('before', ['b1', 'before'])
assert.deepEqual(parallel.order, [...both, '31:0', '42:0'])
assert.deepEqual(publish('review', ['review']), parallel)
const accepted = publish('accepted', ['accepted'])
assert.deepEqual(accepted.order, [...parallel.order, '31:1'])
const undone = publish('undone', ['undone'])
assert.deepEqual(undone.clocks, accepted.clocks)
assert.deepEqual(undone.order, parallel.order)
assert.ok(!covers(accepted, undone))
assert.deepEqual(publish('accepted', ['undone']), undone)
const restored = publish('restored', ['restored'])
assert.deepEqual(restored.order, [...parallel.order, '31:2'])
assert.deepEqual(publish('b0', ['restored']), restored)
assert.deepEqual(publish('b2', ['restored']), restored)
assert.deepEqual(restored, reopen(['b2']))
console.log('PASS checkpoint covers both heads, stale acceptance cannot reverse Undo, late duplicates ignored')
