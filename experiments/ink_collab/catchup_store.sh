#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-catchup-store.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
cd "$work"
if [[ -z ${NODE_PATH:-} ]]; then
    npm install --offline --ignore-scripts --no-fund --no-audit --logs-max=0 \
        --prefix "$PWD" yjs@13.6.33
fi
cp "$here/catchup.cjs" trial.cjs
cat >> trial.cjs <<'JS'

const fs = require('node:fs')
for (const [id, job] of [[1, first], [2, second]]) {
  assert.equal(job.wire.length, 73818)
  job.chunks.forEach((part, i) => fs.writeFileSync(`part-${id}-${i}`, part))
}
require('node:child_process').execFileSync('python3', [process.argv[2]], { stdio: 'inherit' })
const readBack = id => fs.readFileSync(`restored-${id}`)
assert.deepEqual(readBack(1), first.wire)
assert.deepEqual(readBack(2), second.wire)

// This peer added a stroke offline while the sender replaced mark 20.
const offline = doc(), opposite = doc()
offline.clientID = 22
checkedApply(offline, readBack(1))
strokes(offline).push([mark(55)])
const local = encode(offline)
checkedApply(offline, readBack(2))
checkedApply(opposite, second.wire)
checkedApply(opposite, local)
assert.deepEqual(strokes(offline).toArray(), strokes(opposite).toArray())
assert.deepEqual(strokes(offline).toArray().map(v => Uint8Array.from(v)), [10, 30, 40, 55].map(mark))
assert.deepEqual(Y.encodeStateVector(offline), Y.encodeStateVector(opposite))
assert.deepEqual(Y.decodeUpdate(encode(offline)).ds.clients, Y.decodeUpdate(encode(opposite)).ds.clients)
console.log('PASS recovered V1 bytes, strokes 10/30/40/55, clocks and deletion ranges')
JS
nice -n 18 node trial.cjs "$here/catchup_store.py"
