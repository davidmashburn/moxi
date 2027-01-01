// Trusted offline fixture, one sender and room. Never apply a partial V1 update.
const assert = require('node:assert/strict')
const Y = require('yjs')
assert.equal(require('yjs/package.json').version, '13.6.33')
const LIMIT = 65536, BODY = 32768, HEADER = 12, BUDGET = 4 * BODY
const doc = () => new Y.Doc({ gc: false })
const strokes = d => d.getArray('ink.strokes')
const encode = d => Buffer.from(Y.encodeStateAsUpdate(d))

function mark(x) {
  const bytes = Buffer.alloc(16 + 24 * 1024)
  const header = [bytes.length, 1, 0x087f81ff, 1024]
  header.forEach((v, i) => bytes.writeUInt32LE(v, 4 * i))
  for (let i = 0; i < 1024; ++i) {
    bytes.writeDoubleLE(x, 16 + 24 * i)
    bytes.writeDoubleLE((7 + i % 300) / 2, 24 + 24 * i)
    bytes.writeDoubleLE(5, 32 + 24 * i)
  }
  return Uint8Array.from(bytes)
}

function frames(id, wire) {
  const out = []
  for (let offset = 0; offset < wire.length; offset += BODY) {
    const head = Buffer.alloc(HEADER)
    head.writeUInt32LE(id)
    head.writeUInt32LE(wire.length, 4)
    head.writeUInt32LE(offset, 8)
    out.push(Buffer.concat([head, wire.subarray(offset, offset + BODY)]))
  }
  return out
}

// One slot per expected generation, with fixed offsets. Discard the slot on cancel.
function assemble(id, target) {
  let total = 0
  const parts = new Map()
  return frame => {
    assert.ok(frame.length > HEADER && frame.length <= LIMIT)
    assert.equal(frame.readUInt32LE(), id, 'wrong generation')
    const size = frame.readUInt32LE(4), offset = frame.readUInt32LE(8)
    assert.ok(size > 0 && size <= BUDGET && (!total || size === total))
    assert.ok(offset < size && offset % BODY === 0)
    const part = frame.subarray(HEADER)
    assert.equal(part.length, Math.min(BODY, size - offset))
    total = size
    if (parts.has(offset)) {
      assert.ok(parts.get(offset).equals(part), 'conflicting duplicate')
      return
    }
    parts.set(offset, Buffer.from(part))
    if (parts.size !== Math.ceil(total / BODY)) return
    const wire = Buffer.concat(Array.from({ length: parts.size }, (_, i) => parts.get(i * BODY)))
    checkedApply(target, wire)
    return wire
  }
}

function checkedApply(target, wire) {
  const scratch = doc()
  Y.applyUpdate(scratch, encode(target))
  Y.applyUpdate(scratch, wire)
  assert.ok(!scratch.store.pendingStructs && !scratch.store.pendingDs, 'missing base')
  Y.applyUpdate(target, wire)
}

const source = doc()
source.clientID = 11
strokes(source).push([mark(10)])
const prefix = encode(source), remembered = Y.encodeStateVector(source)
strokes(source).push([mark(99), mark(20), mark(30)])
strokes(source).delete(1) // Never shared.
const gc = new Y.Doc()
function send(id, expected) {
  const raw = encode(source)
  Y.applyUpdate(gc, raw)
  const wire = encode(gc)
  const binary = bytes => Y.decodeUpdate(bytes).structs.flatMap(s => s.content.getContent())
  assert.ok(binary(raw).some(v => Buffer.from(v).equals(mark(99))))
  assert.deepEqual(binary(wire).map(v => Uint8Array.from(v)), expected.map(mark))
  assert.ok(wire.length > LIMIT && wire.length <= BUDGET)
  const chunks = frames(id, wire)
  const direct = doc()
  Y.applyUpdate(direct, wire)
  assert.deepEqual(strokes(direct).toArray().map(v => Uint8Array.from(v)), expected.map(mark))
  console.log('generation', id, 'raw', raw.length, 'GC', wire.length, 'chunks', chunks.map(p => p.length))
  return { chunks, wire, direct }
}

const first = send(1, [10, 20, 30])
const diff = Y.encodeStateAsUpdate(gc, remembered)
strokes(source).delete(1)
strokes(source).push([mark(40)])
const second = send(2, [10, 30, 40])
const [a, b] = [first.chunks, second.chunks]
assert.equal(first.wire.length, second.wire.length)
assert.ok(!a[1].subarray(HEADER).equals(b[1].subarray(HEADER)))
const target = doc(), blank = encode(target)
let updates = 0
target.on('update', () => ++updates)
const [one, two] = [assemble(1, target), assemble(2, target)]
assert.equal(one(a[2]), undefined)
assert.equal(two(b[0]), undefined)
assert.equal(one(a[2]), undefined)
assert.throws(() => one(b[1]), /wrong generation/)
assert.throws(() => two(a[2]), /wrong generation/)
assert.throws(() => one(a[1].subarray(0, -1)), assert.AssertionError)
const oversized = Buffer.from(a[1])
oversized.writeUInt32LE(BUDGET + 1, 4)
assert.throws(() => assemble(1, target)(oversized), assert.AssertionError)
const conflict = Buffer.from(a[2])
conflict[HEADER] ^= 1
assert.throws(() => one(conflict), /conflicting duplicate/)
assert.equal(one(a[0]), undefined)
assert.equal(two(b[1]), undefined)
assert.deepEqual(encode(target), blank)
assert.equal(updates, 0)
for (const [add, last, expected] of [[one, a[1], first], [two, b[2], second]]) {
  const before = updates
  const assembled = add(last)
  assert.deepEqual(assembled, expected.wire)
  const direct = expected.direct
  assert.deepEqual(strokes(target).toArray(), strokes(direct).toArray())
  assert.deepEqual(Y.encodeStateVector(target), Y.encodeStateVector(direct))
  assert.deepEqual(Y.decodeUpdate(encode(target)).ds.clients, Y.decodeUpdate(expected.wire).ds.clients)
  assert.equal(add(last), undefined)
  assert.equal(updates, before + 1)
}

const intact = doc(), lost = doc(), guarded = doc()
Y.applyUpdate(intact, prefix)
checkedApply(intact, diff)
assert.deepEqual(encode(intact), encode(first.direct))
Y.applyUpdate(lost, diff) // Returns normally, but the original first mark is missing.
assert.ok(lost.store.pendingStructs)
assert.equal(strokes(lost).length, 0)
assert.throws(() => checkedApply(guarded, diff), /missing base/)
assert.deepEqual(encode(guarded), blank)
checkedApply(guarded, first.wire)
assert.deepEqual(encode(guarded), encode(first.direct))
console.log('diff', diff.length, 'intact strokes', strokes(intact).length,
  'forgotten baseline strokes', strokes(lost).length, 'pending', !!lost.store.pendingStructs)
console.log('PASS complete vs assembled, interruptions, duplicates, generations and recovery')
