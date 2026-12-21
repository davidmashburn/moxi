// Optional independent Yjs oracle for the two local journals after restart.
'use strict'
const assert = require('node:assert/strict')
const { execFileSync } = require('node:child_process')
const Y = require('yjs')
assert.equal(require('yjs/package.json').version, '13.6.33')

const seed = [1, 2, 3, 4, 5]
const merged = [9, 2, 7, 4, 5]
const final = [...merged, 'sum of square']
function read(file, actors, offline, origins) {
  const query = sql => execFileSync('sqlite3', ['-readonly', file, sql], { encoding: 'utf8' }).trim()
  const workspace = query('SELECT workspace FROM ymo_head')
  const rows = query('SELECT seq, stream, actor, substr(CAST(binding AS TEXT), 1, 1), hex(payload) FROM ymo_updates ORDER BY seq')
    .split('\n').map(line => line.split('|'))
  const doc = new Y.Doc({ gc: false })
  const array = doc.getArray('scratchpad')
  assert.equal(rows.length, 4)
  for (const [i, [seq, stream, actor, origin, payload]] of rows.entries()) {
    assert.deepEqual([+seq, +stream, +actor, origin], [i + 1, 1, actors[i], origins[i]])
    const bytes = Buffer.from(payload, 'hex')
    Y.applyUpdate(doc, bytes)
    Y.applyUpdate(doc, bytes)
    assert.deepEqual(array.toArray(), [seed, offline, merged, final][i])
    assert.equal(doc.store.pendingStructs, null)
    assert.equal(doc.store.pendingDs, null)
  }
  return { workspace, packet: Y.encodeStateAsUpdate(doc), rows }
}
const server = read('server.db', [1, 2, 4, 3], [1, 2, 7, 4, 5], 'LLRL')
const client = read('client.db', [1, 4, 2, 3], [9, 2, 3, 4, 5], 'LLRR')
assert.notEqual(server.workspace, client.workspace)
assert.deepEqual(server.packet, client.packet)
for (const [i, j] of [0, 2, 1, 3].entries()) {
  assert.equal(server.rows[i][4], client.rows[j][4])
}
console.log('PASS Yjs replay of both local histories, duplicate delivery and opposite edit orders')
