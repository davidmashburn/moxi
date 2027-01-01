// Run inside relay.sh's disposable fixture directory. Inspect updates before receiver GC.
const assert = require('node:assert/strict')
const { readFileSync: read } = require('node:fs')
const Y = require('yjs')
assert.equal(require('yjs/package.json').version, '13.6.33')
const [teal, violet, coral] = [0x087f81ff, 0x8054cdff, 0xed6258ff]
const id = ({client, clock}) => client + ':' + clock
const a0 = ['11:0', '11:1', '11:2'], b0 = ['22:0'], hidden = '11:3'
const b1 = [...a0, ...b0, '42:0'], before = [...a0, ...b0, '31:0']
const review = [...before, '42:0'], accepted = [...review, '31:1'], restored = [...review, '31:2']
const cases = {a0, b0, b1, before, preview: before, review, accepted, undone: review, restored, b2: restored}

function arcs(x, y, curves) {
  const p = [[x, y]]
  for (const [ax, ay, bx, by, ex, ey] of curves) {
    const [sx, sy] = p.at(-1)
    for (let i = 1; i <= 18; ++i) {
      const t = i / 18, u = 1 - t
      const at = (s, a, b, e) => u*u*u*s + 3*u*u*t*a + 3*u*t*t*b + t*t*t*e
      p.push([at(sx, ax, bx, ex), at(sy, ay, by, ey)])
    }
  }
  return p
}
const wing = arcs(182, 182, [[151,99,48,51,45,111], [42,163,83,203,123,214],
  [64,217,60,303,107,313], [148,324,182,269,182,222], [182,201,159,195,137,182],
  [87,153,93,120,120,142], [133,152,136,161,138,165]])
const body = arcs(158, 88, [[155,62,190,93,197,145], [204,185,217,278,200,278],
  [183,278,196,185,203,145], [210,93,245,62,242,88]])
const marks = new Map()
function mark(key, rgba, points) {
  const b = Buffer.alloc(16 + 24 * points.length)
  ;[b.length, 1, rgba, points.length].forEach((n, i) => b.writeUInt32LE(n, 4*i))
  points.forEach(([x,y], i) => {
    b.writeDoubleLE(x, 16 + 24*i)
    b.writeDoubleLE(y, 24 + 24*i)
    b.writeDoubleLE(5, 32 + 24*i)
  })
  marks.set(key, b)
}
for (const [i, x] of [10,20,30,99].entries())
  mark('11:' + i, teal, Array.from({length: 1024}, (_, j) => [x, (7 + j%300)/2]))
// Permit rounding only in the independent cubic calculation. Freeze the first XY
// samples for byte-exact checks of every copy, reflection and editable SVG row.
function source(name, key, rgba, points) {
  const s = Y.decodeUpdate(read(name + '.bin')).structs.find(s => id(s.id) === key)
  const b = Buffer.from(s.content.getContent()[0])
  let max = 0, changed = 0
  const xy = points.map((p, i) => p.map((v, j) => {
    const value = b.readDoubleLE(16 + 24*i + 8*j)
    max = Math.max(max, Math.abs(value - v))
    if (value !== v) changed++
    return value
  }))
  console.log(name, key, 'rounded coordinates', changed, 'of', 2*xy.length, 'max absolute error', max)
  assert.ok(max <= 1e-13, name)
  mark(key, rgba, xy)
  return xy
}
source('b0', '22:0', violet, body)
mark('42:0', violet, [[200,137]])
const original = source('before', '31:0', teal, wing)
for (const key of ['31:1', '31:2']) mark(key, coral, original.map(([x,y]) => [400-x, y]))

function inspect(bytes, name, live, deleted, local) {
  const {structs, ds} = Y.decodeUpdate(bytes)
  const seen = [], removed = []
  for (const [client, ranges] of ds.clients)
    for (const {clock, len} of ranges)
      for (let j = 0; j < len; j++) removed.push(id({client, clock: clock+j}))
  assert.deepEqual(removed.sort(), deleted, name)
  for (const s of structs) {
    assert.ok(s instanceof Y.Item && s.length === 1, name)
    const key = id(s.id)
    seen.push(key)
    if (s.content instanceof Y.ContentDeleted) {
      assert.ok(deleted.includes(key) && !(local && name === 'a0'), name)
    } else {
      assert.ok(s.content instanceof Y.ContentBinary && (local || live.includes(key)), name)
      assert.ok(marks.get(key).equals(s.content.getContent()[0]), name + ' payload ' + key)
    }
  }
  assert.deepEqual(seen.sort(), [...live, ...deleted].sort(), name)
}

function apply(doc, bytes, name, expected = cases[name]) {
  const array = doc.getArray('ink.strokes')
  Y.applyUpdate(doc, bytes)
  assert.equal(doc.store.pendingStructs, null, name)
  assert.equal(doc.store.pendingDs, null, name)
  const order = array.toArray().map((value, i) => {
    const key = id(Y.createRelativePositionFromTypeIndex(array, i).item)
    assert.ok(marks.get(key).equals(value), name + ' live ' + key)
    return key
  })
  assert.deepEqual([...order].sort(), [...expected].sort(), name)
  return {order, vector: Y.decodeStateVector(Y.encodeStateVector(doc)),
    deleted: Y.decodeUpdate(Y.encodeStateAsUpdate(doc)).ds.clients}
}

// Compare the uncompressed Ink metadata rows in actual Y.Array order, including the tap.
function checkSvg(name, order) {
  const svg = read(name + '.svg', 'utf8')
  const b = Buffer.from(svg.match(/<metadata id="moxi-drawing-v1">([\s\S]+?)<\/metadata>/)[1], 'base64')
  assert.equal(b.toString('ascii', 0, 8), 'MOXISVG1')
  assert.equal(b.readUInt32LE(12), 0)
  assert.equal(b.readBigUInt64LE(40), BigInt(order.length))
  let pos = 64 + 16*b.readUInt32LE(32)
  const colors = order.map(key => {
    const m = marks.get(key), n = m.readUInt32LE(12), rgba = m.readUInt32LE(8)
    assert.equal(b.toString('ascii', pos, pos+4), 'MARK')
    assert.equal(b.readUInt32LE(pos+8), rgba)
    assert.equal(b.readBigUInt64LE(pos+16), BigInt(n))
    assert.ok(b.subarray(pos+64, pos+64+n*24).equals(m.subarray(16)), name + ' SVG ' + key)
    pos += 64 + n*24
    return [rgba>>>24, rgba>>>16 & 255, rgba>>>8 & 255].join(',')
  })
  assert.equal(pos+8, b.length)
  const paths = svg.match(/<path\b[^>]*>/g)
  assert.deepEqual(paths.map(p => p.match(/(?:stroke|fill)="rgb\(([^)]+)\)"/)[1]), colors, name)
}

const fresh = () => new Y.Doc({gc: false})
const continuing = fresh(), states = {}
for (const [name, live] of Object.entries(cases)) {
  const deleted = name === 'b0' ? [] : [hidden]
  if (['undone', 'restored', 'b2'].includes(name)) deleted.push('31:1')
  const checked = read(name + '.bin'), local = read(name + '.private')
  inspect(checked, name, live, deleted, false)
  inspect(local, name, live, deleted, true)
  const state = states[name] = apply(fresh(), checked, name)
  assert.deepEqual(apply(fresh(), local, name), state, name)
  checkSvg(name, state.order)
  if (['b1', 'accepted', 'undone', 'restored'].includes(name))
    for (let i = 0; i < 2; ++i) assert.deepEqual(apply(continuing, checked, name), state, name)
}
for (const ext of ['bin', 'private', 'svg'])
  assert.ok(read('before.' + ext).equals(read('preview.' + ext)))
assert.deepEqual(states.b2, states.restored)
assert.deepEqual(states.review.order, states.undone.order)
assert.deepEqual(states.accepted.order.map(k => k === '31:1' ? '31:2' : k), states.restored.order)
for (const [a,b] of [['review','undone'], ['accepted','restored'], ['restored','b2']])
  assert.ok(read(a + '.svg').equals(read(b + '.svg')))
console.log('PASS Yjs 10 fresh checked/private pairs, exact editable marks, hidden 99 only private, duplicate delivery through Undo/Redo')

// A receipt keyed by delta bytes collides even without deletions. A re-opened
// recipient has lost its baseline, but the sender still uses its last vector.
{
  const { isDeepStrictEqual: same } = require('node:util')
  const sender = fresh(), receiver = fresh()
  const initial = read('b0.bin')
  const prior = apply(receiver, initial, 'b0')
  assert.deepEqual(apply(sender, initial, 'b0'), prior)
  const receipt = Buffer.from(Y.encodeStateAsUpdate(sender, Y.encodeStateVector(receiver)))
  sender.clientID = 42
  sender.getArray('ink.strokes').push([Uint8Array.from(marks.get('42:0'))])
  const full = Y.encodeStateAsUpdate(sender), expected = [...b0, '42:0']
  const target = apply(receiver, full, 'body plus tap', expected)
  assert.notDeepEqual(target.vector, prior.vector)
  assert.equal(target.deleted.size, 0)
  const held = Y.encodeStateAsUpdate(sender, Y.encodeStateVector(receiver))
  assert.ok(receipt.equals(held))
  assert.equal(receipt.toString('hex'), '0000')
  receiver.destroy()
  const reopened = fresh()
  const missing = apply(reopened, held, 'lost baseline', [])
  assert.equal(missing.vector.size, 0)
  assert.equal(missing.deleted.size, 0)
  // In this isolated case there are no additional local edits, so require equality.
  const acknowledge = (identity, state) => same(identity, target) && same(state, target)
  assert.equal(acknowledge(prior, target), false)
  assert.equal(acknowledge(target, missing), false)
  const retried = apply(reopened, full, 'full retry', expected)
  assert.ok(acknowledge(target, retried))
  console.log('PASS delta 0000 collided across 1 and 2 strokes, empty reopen had no pending data,',
    full.length, 'byte full retry restored both')
}
