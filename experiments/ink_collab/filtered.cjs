// Inspect the actual decimal Pair bytes printed by filtered_test.mojo.
const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const Y = require('yjs')
assert.equal(require('yjs/package.json').version, '13.6.33')
const lines = readFileSync('report', 'utf8').split('\n')
function frames(label) {
  const selected = lines.filter(line => line.startsWith(label))
  assert.equal(selected.length, 4)
  return selected.map(line => update(Uint8Array.from(JSON.parse(line.slice(label.length)))))
}

function update(frame) {
  let offset = 0
  function read() {
    let n = 0
    for (let power = 1; power <= 2 ** 28; power *= 128) {
      assert.ok(offset < frame.length)
      const byte = frame[offset++]
      n += (byte & 127) * power
      if (byte < 128) return n
    }
    assert.fail('oversize header field')
  }
  for (const expected of [0x494e4b, 1, 7, 8, 9, 1, 2]) assert.equal(read(), expected)
  assert.equal(read(), frame.length - offset)
  return frame.slice(offset)
}

const originals = frames('Original ')
const heads = frames('Pair ')
const expected = [[], [0x778899], [0x445566], [0x112233]]
const clocks = [1, 2, 3, 3]
for (const [i, head] of heads.entries()) {
  const { structs, ds } = Y.decodeUpdate(head)
  assert.deepEqual(structs.flatMap(item => item.content.getContent()), expected[i])
  const raw = Y.decodeUpdate(originals[i])
  const values = raw.structs.flatMap(item => item.content.getContent())
  const writer = structs[0].id.client
  const deleted = ds.clients.get(writer)
  assert.equal(writer, 41)
  assert.equal(values.length, clocks[i])
  assert.equal(deleted.length, 1)
  assert.equal(deleted[0].clock, 0)
  assert.equal(deleted[0].len, clocks[i] - expected[i].length)
  assert.deepEqual(raw.ds.clients, ds.clients)
  assert.deepEqual(values.slice(deleted[0].len), expected[i])
  const hex = color => '#' + color.toString(16).padStart(6, '0')
  console.log('Yjs writer', writer, 'live', expected[i].map(hex),
    'deleted clocks', values.slice(0, deleted[0].len).map((_, clock) => clock),
    'removed RGBs', values.slice(0, deleted[0].len).map(hex))
  const peer = new Y.Doc({ gc: false })
  Y.applyUpdate(peer, head)
  Y.applyUpdate(peer, head)
  assert.deepEqual(Object.values(peer.getMap('ink.fills').toJSON()), expected[i])
  assert.deepEqual([...Y.decodeStateVector(Y.encodeStateVector(peer))], [[41, clocks[i]]])
}
// Only these two frames come from a single timeline in the disclosure test.
const peer = new Y.Doc()
Y.applyUpdate(peer, heads[2])
Y.applyUpdate(peer, heads[1])
assert.equal(peer.getMap('ink.fills').get('upper-left'), 0x445566)
console.log('PASS Yjs 13.6.33 decoded all four filtered Pair frames and an older overwrite after Undo')
