#!/usr/bin/env python3
"""Fresh-process and malformed local snapshot regression. No native host/UI."""
import json
from pathlib import Path
import subprocess
import sys

root = Path(sys.argv[1]).resolve()
exe = Path(sys.argv[2]).resolve()
root.mkdir(exist_ok=True)

def run(*args):
    subprocess.run([str(exe), *map(str, args)], check=True)

run('write', root)
run('read', root)
for name in ('', '-next'):
    for ext in ('json', 'svg'):
        expected = (root / f'expected{name}.{ext}').read_bytes()
        actual = (root / f'restored{name}.{ext}').read_bytes()
        assert actual == expected, (name, ext)
assert (root/'expected-find.json').read_bytes() == (root/'restored-find.json').read_bytes()
saved = json.loads((root/'saved.json').read_text())
baseline = json.loads((root/'original-reload.json').read_text())
assert baseline != saved
assert baseline[5][0:3] != saved[5][0:3]  # camera is lost on original import
assert all(not node[-1] for node in baseline[3]) and any(node[-1] for node in saved[3])

cases = {}
def clone():
    return json.loads(json.dumps(saved))
x=clone(); x[0]=999; cases['unknown-version']=x
x=clone(); x[3].pop(); cases['missing-node-state']=x
x=clone(); x[3][0][0]='missing'; cases['unknown-node-state']=x
x=clone(); x[3][1]=x[3][0]; cases['duplicate-node-state']=x
x=clone(); x[1].pop(0); cases['missing-linked-node']=x
x=clone(); x[5][3]='missing'; cases['missing-selected-node']=x
x=clone(); x[3][0][1]=0x7ff0000000000000; cases['infinite-position']=x
x=clone(); x[5][0]=0; cases['zero-zoom']=x
x=clone(); x[4][1]=0; cases['zero-charge']=x
x=clone(); x[5][7]=99; cases['unknown-tools']=x
x=clone(); x[5][8]=99; cases['invalid-query-cursor']=x
for name, value in cases.items():
    path = root/f'reject-{name}.json'
    path.write_text(json.dumps(value, ensure_ascii=False))
    run('reject', root, path)
path = root/'reject-truncated.json'; path.write_text((root/'saved.json').read_text()[:-1]); run('reject',root,path)
path = root/'reject-trailing.json'; path.write_text((root/'saved.json').read_text()+' []'); run('reject',root,path)
print('PASS: fresh-process JSON/SVG equality before and after solver step; Find parity; original import control; 13 transactional rejection cases; paused/empty controls')
