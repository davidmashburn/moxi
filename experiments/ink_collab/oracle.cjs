// Run in oracle.sh's temporary directory with an independent Yjs installation.
const assert = require('node:assert/strict')
const { execFileSync } = require('node:child_process')
const { readFileSync, writeFileSync } = require('node:fs')
const Y = require('yjs')

assert.equal(require('yjs/package.json').version, '13.6.33')
const left = { 'upper-left': 0xff0000 }
const right = { 'upper-right': 0x00ff00 }
const merged = { ...left, ...right }
const blue = { 'upper-right': 0x0000ff }
const repainted = { 'upper-right': 0xff0000 }

function apply(doc, name, expected) {
  Y.applyUpdate(doc, readFileSync(name + '.bin'))
  assert.deepEqual(doc.getMap('ink.fills').toJSON(), expected, name)
}

function fresh(name, expected) {
  const doc = new Y.Doc()
  apply(doc, name, expected)
  return doc
}

execFileSync('./oracle', ['export'], { stdio: 'inherit' })
const a = fresh('left', left)
const b = fresh('right', right)
apply(a, 'right', merged)
apply(b, 'left', merged)
fresh('merged', merged)
fresh('undo', right)
fresh('delayed', right)
apply(a, 'undo', right)
apply(a, 'left', right)
apply(a, 'left', right)

// Supply only the JS overwrite, including its dependency on Mojo's green fill.
a.clientID = 4
const before = Y.encodeStateVector(a)
a.getMap('ink.fills').set('upper-right', blue['upper-right'])
const delta = Y.encodeStateAsUpdate(a, before)
writeFileSync('js-delta.bin', delta)
execFileSync('./oracle', ['resume'], { stdio: 'inherit' })

// Check both a clean import and convergence with the original Yjs writer.
fresh('repaint', repainted)
apply(a, 'repaint', repainted)
apply(a, 'js-delta', repainted)
fresh('restored', blue)
apply(a, 'restored', blue)
apply(a, 'repaint', blue)
console.log('Yjs 13.6.33 passed offline merge, undo, duplicate delivery and JS → Mojo → JS edits')
