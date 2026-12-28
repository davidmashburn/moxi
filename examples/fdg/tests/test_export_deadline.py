"""C-only export deadline regression: python3 examples/fdg/tests/test_export_deadline.py.

FDG_EXPORT_TEST_ROOT optionally selects the directory for temporary fixtures.
"""
import base64
import errno
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time

NATIVE = Path(__file__).resolve().parents[3] / 'native/svg_export.c'
PNG = base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aDn8AAAAASUVORK5CYII=')
SENTINEL = b'keep-existing-destination'

DRIVER = r'''
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
// Keep even the source's hard-coded /tmp input inside this private fixture.
// The replacement fits in the original stack buffer and preserves mkstemp.
static int private_mkstemp(char *pattern) {
    if (!strncmp(pattern, "/tmp/moxi-fdg-export-", 21))
        strcpy(pattern, "input-XXXXXX");
    return mkstemp(pattern);
}
#define mkstemp private_mkstemp
#include SOURCE
#undef mkstemp
int main(int argc, char **argv) {
    if (argc != 3) return 99;
    int status = moxi_write_svg_export("<svg xmlns=\"http://www.w3.org/2000/svg\"/>", argv[1], argv[2]);
    int result = 0;
    errno = 0;
    pid_t leftover = waitpid(-1, &result, WNOHANG);
    printf("{\"status\":%d,\"leftover_wait\":%ld,\"wait_errno\":%d}\n", status, (long)leftover, errno);
    return 0;
}
'''

CONVERTER = '''#!PYTHON
import json, os, pathlib, signal, sys, time
output = pathlib.Path(sys.argv[sys.argv.index('--output')+1])
info = {'pid': os.getpid(), 'group': os.getpgrp(), 'input': sys.argv[-1], 'output': str(output)}
pathlib.Path('child.json').write_text(json.dumps(info))
mode = os.environ['FDG_TEST_MODE']
if mode == 'hang':
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    time.sleep(60)
if mode == 'fail':
    sys.exit(7)
if mode == 'empty':
    sys.exit(0)
time.sleep(float(os.environ.get('FDG_TEST_DELAY', '0.15')))
output.write_bytes(pathlib.Path('payload.png').read_bytes())
'''.replace('PYTHON', sys.executable)


def build(source, output):
    driver = output.with_suffix('.c')
    driver.write_text(DRIVER)
    cmd = ['cc', '-std=c11', '-O2', '-Wall', '-Wextra', '-Werror',
           '-DSOURCE=' + json.dumps(str(source)), str(driver), '-o', str(output)]
    subprocess.run(cmd, check=True, capture_output=True, timeout=30)


def run_case(binary, root, name, mode='slow', timeout_ms='1000', delay='0.15',
             watchdog=3, expected=0, suffix='png'):
    target = root / ('keep.' + suffix)
    target.write_bytes(SENTINEL)
    (root / 'child.json').unlink(missing_ok=True)
    env = dict(os.environ, MOXI_FDG_RSVG=str(root / 'converter'),
               MOXI_FDG_EXPORT_TIMEOUT_MS=timeout_ms, FDG_TEST_MODE=mode,
               FDG_TEST_DELAY=delay)
    if mode == 'missing':
        env['MOXI_FDG_RSVG'] = str(root / 'missing-converter')
    start = time.monotonic()
    proc = subprocess.Popen([str(binary), str(target), suffix], cwd=root, env=env,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            start_new_session=True)
    intervened = False
    try:
        try:
            stdout, stderr = proc.communicate(timeout=watchdog)
        except subprocess.TimeoutExpired:
            intervened = True
            # Only kill the converter this private fixture recorded. Let the
            # real export call reap it and clean up; the outer guard remains.
            info = json.loads((root / 'child.json').read_text())
            assert info['group'] in (proc.pid, info['pid']), info
            os.kill(info['pid'], signal.SIGKILL)
            stdout, stderr = proc.communicate(timeout=2)
    finally:
        if proc.poll() is None:
            os.killpg(proc.pid, signal.SIGKILL)
            proc.wait(timeout=2)
    assert proc.returncode == 0, (name, proc.returncode, stderr)
    result = json.loads(stdout)
    result.update(name=name, elapsed_ms=round((time.monotonic()-start)*1000, 1),
                  outer_watchdog=intervened)
    info_path = root / 'child.json'
    info = json.loads(info_path.read_text()) if info_path.exists() else None
    result['preserved'] = target.read_bytes() == SENTINEL
    result['temporary_files'] = [p.name for p in root.iterdir()
                                 if p.name.startswith(('.tmp.', 'input-'))]
    result['reaped'] = result['leftover_wait'] == -1 and result['wait_errno'] == errno.ECHILD
    result['child_gone'] = None
    if info:
        try:
            os.kill(info['pid'], 0)
        except ProcessLookupError:
            result['child_gone'] = True
        else:
            result['child_gone'] = False
    assert result['status'] == expected, result
    assert not intervened, result
    assert result['reaped'] and not result['temporary_files'], result
    assert result['child_gone'] is not False, result
    assert result['preserved'] == (expected != 0), result
    if expected == 0:
        assert target.read_bytes().startswith(b'<svg' if suffix == 'svg' else b'\x89PNG'), result
    return result


def main():
    rows = []
    with tempfile.TemporaryDirectory(prefix='fdg-deadline-',
                                     dir=os.environ.get('FDG_EXPORT_TEST_ROOT')) as temp:
        root = Path(temp)
        binary = root / 'deadline'
        build(NATIVE, binary)
        converter = root / 'converter'
        converter.write_text(CONVERTER)
        converter.chmod(0o700)
        (root / 'payload.png').write_bytes(PNG)
        rows.append(run_case(binary, root, 'stalled', mode='hang', timeout_ms='150', expected=4))
        rows.append(run_case(binary, root, 'retry-normal-slow', delay='0.25'))
        rows.append(run_case(binary, root, 'short-budget', delay='0.25', timeout_ms='100', expected=4))
        rows.append(run_case(binary, root, 'retry-longer-budget', delay='0.25', timeout_ms='1000'))
        rows.append(run_case(binary, root, 'ordinary-converter-error', mode='fail', expected=3))
        rows.append(run_case(binary, root, 'missing-converter', mode='missing', expected=2))
        rows.append(run_case(binary, root, 'empty-converter-output', mode='empty', expected=3))
        rows.append(run_case(binary, root, 'svg-bypasses-converter', mode='hang', timeout_ms='1', suffix='svg'))
        for invalid in ('0', '-1', 'bad', '99999999999999999999999'):
            rows.append(run_case(binary, root, 'invalid-budget-' + invalid, timeout_ms=invalid))
    print('PASS: export deadline, child reaping, cleanup, preservation, slow retry, distinct errors')


if __name__ == '__main__':
    main()
