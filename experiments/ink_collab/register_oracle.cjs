// Independent small-history projection. Expand prefixes explicitly.
const assert = require('node:assert/strict')
const { execFileSync } = require('node:child_process')
const { readFileSync, writeFileSync } = require('node:fs')
const Y = require('yjs')
assert.equal(require('yjs/package.json').version, '13.6.33')

const ROOT = 'ink.paint'
const DROP = 'withdraw/'
const TEAL = 0x168a88, IRIS = 0x8657cd, CORAL = 0xef645d, GOLD = 0xe69d23
const both = { '1/2': TEAL, '2/1': IRIS }
const earlier = { '1/1': TEAL, '2/1': IRIS }
const js = { '4/1': CORAL }
const local = { '3/1': GOLD }

function check(doc, expected) {
  const records = doc.getMap(ROOT)
  const paints = new Map()
  const covered = new Set()
  for (const [id, value] of records) {
    if (id.startsWith(DROP)) {
      assert.equal(value, 1)
      continue
    }
    if (records.has(DROP + id)) continue
    const [rgb, ...past] = value.split(' ')
    paints.set(id, Number(rgb))
    for (const key of past) {
      const [actor, index] = key.split('/')
      for (let i = 1; i <= Number(index); i++) covered.add(actor + '/' + i)
    }
  }
  for (const id of covered) paints.delete(id)
  assert.deepEqual(Object.fromEntries(paints), expected)

  // Cross-check application authorship against actual Yjs struct IDs.
  const items = Y.decodeUpdate(Y.encodeStateAsUpdate(doc)).structs
  assert.equal(items.length, records.size)
  for (const item of items) {
    const key = item.parentSub
    const id = key.startsWith(DROP) ? key.slice(DROP.length) : key
    assert.equal(item.id.client, Number(id.split('/')[0]), key)
  }
}

function apply(doc, name, expected) {
  const bytes = readFileSync(name + '.bin')
  for (let retry = 0; retry < 2; retry++) {
    Y.applyUpdate(doc, bytes)
    check(doc, expected)
  }
}

const run = phase => execFileSync('./register_oracle', [phase], { stdio: 'inherit' })
run('export')
const a = new Y.Doc()
apply(a, 'a', { '1/2': TEAL })
apply(a, 'b', both)
const b = new Y.Doc()
apply(b, 'b', { '2/1': IRIS })
apply(b, 'a', both)
apply(new Y.Doc(), 'merged', both)
apply(b, 'withdrawn', earlier)
apply(b, 'merged', earlier)

// Writer 4 saw both alternatives but has not heard about writer 1's undo.
a.clientID = 4
const before = Y.encodeStateVector(a)
a.getMap(ROOT).set('4/1', [CORAL, '1/2', '2/1'].join(' '))
const delta = Y.encodeStateAsUpdate(a, before)
assert.equal(Y.decodeUpdate(delta).structs.length, 1)
writeFileSync('js.bin', delta)
apply(a, 'withdrawn', js)
apply(b, 'js', js)
run('resume')
apply(a, 'paint', local)
const [, ...dependencies] = a.getMap(ROOT).get('3/1').split(' ')
assert.deepEqual(dependencies.sort(), ['1/2', '2/1', '4/1'])
apply(a, 'restored', js)
apply(a, 'paint', js)
apply(new Y.Doc(), 'restored', js)
assert.deepEqual([...a.getMap(ROOT).keys()].filter(k => k.startsWith(DROP)).sort(),
  ['withdraw/1/2', 'withdraw/3/1'])
console.log('PASS Yjs 13.6.33 register merge, authorship, sparse inheritance, retries and local withdrawal')
