"""Kill only owned children at real atomic-save boundaries, then reopen fresh.

Build storage_crash_driver.cpp with the same C++17/libxml2 flags as storage.cpp.
Run: python3 tests/mindmap/storage_crash_test.py /absolute/path/to/driver
This tests process crashes on the current filesystem, not power-loss durability.
"""
from enum import Enum
import hashlib
import json
import os
from pathlib import Path
import select
import signal
import subprocess
import sys
import tempfile

class Stage(str, Enum):
    TEMPORARY_WRITE = 'temporary-write'
    FILE_SYNC = 'file-sync'
    RENAME = 'rename'
    DIRECTORY_SYNC = 'directory-sync'

_build = None
if len(sys.argv) > 1:
    DRIVER = str(Path(sys.argv[1]).resolve())
else:
    # Keep the regression independently runnable without a Mojo installation.
    import atexit
    _build = tempfile.TemporaryDirectory(prefix='moxi-storage-crash-build-')
    atexit.register(_build.cleanup)
    binary = Path(_build.name)/'driver'
    if sys.platform == 'darwin':
        sdk = subprocess.check_output(['xcrun', '--show-sdk-path'], text=True).strip()
        flags = ['-I', sdk+'/usr/include/libxml2']
    else:
        flags = subprocess.check_output(['pkg-config', '--cflags', 'libxml-2.0'], text=True).split()
    source = Path(__file__).with_name('storage_crash_driver.cpp')
    subprocess.run(['clang++', '-std=c++17', '-Wall', '-Wextra', '-Werror', *flags, str(source), '-lxml2', '-o', str(binary)], check=True)
    DRIVER = str(binary)

def digest(text):
    return hashlib.sha256(text.encode()).hexdigest()

def document(label):
    return 'MOXI-MINDMAP\t1\t1\t2\t0\nT\t1\t-1\t1\t0\t0\t0\t' + label + '\t  note\\n日本語\\t🙂  \t\t\t\n'

def call(command, path, *args):
    output = subprocess.check_output([DRIVER, command, str(path), *map(str, args)], text=True, timeout=5)
    lines = output.split('\n')
    assert len(lines) == 6, output
    return bool(int(lines[0])), [''.join(chr(int(cp)) for cp in value.split()) for value in lines[1:5]]

def crash(path, payload, expected, recovery, snapshot, stage):
    receive, send = os.pipe()
    env = dict(os.environ, MOXI_CRASH_STAGE=stage.value, MOXI_CRASH_FD=str(send))
    process = subprocess.Popen([DRIVER, 'write', str(path), str(payload), expected, str(recovery), snapshot], env=env, pass_fds=(send,), stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    os.close(send)
    try:
        ready, _, _ = select.select([receive], [], [], 5)
        assert ready and os.read(receive, 1) == b'X', 'child did not reach boundary'
        child, status = os.waitpid(process.pid, os.WUNTRACED)
        assert child == process.pid and os.WIFSTOPPED(status)
        process.kill()  # This fixture owns this exact child PID.
        stdout, stderr = process.communicate(timeout=5)
        assert process.returncode == -signal.SIGKILL, (stdout, stderr)
    finally:
        os.close(receive)
        if process.poll() is None:
            process.kill()
            process.communicate(timeout=5)

results = []
with tempfile.TemporaryDirectory(prefix='moxi-storage-crash-') as directory:
    root = Path(directory)
    saved, before, after, external, final = [document(label) for label in ('saved · العربية', 'before café', 'after 🙂', 'external writer', 'retry complete')]
    for recovery in (False, True):
        for stage in Stage:
            case = root / (('recovery-' if recovery else 'save-') + stage.value)
            case.mkdir()
            path, payload = case/'map.moxi', case/'payload.txt'
            path.write_text(saved if recovery else before)
            payload.write_text(after)
            expected = digest(saved if recovery else before)
            snapshot = ''
            if recovery:
                envelope = 'MOXI-RECOVERY\t1\t' + expected + '\n' + before
                Path(str(path)+'.recovery').write_text(envelope)
                snapshot = digest(envelope)
            crash(path, payload, expected, int(recovery), snapshot, stage)
            ok, reopened = call('read', path)
            assert ok
            expected_text = before if stage in (Stage.TEMPORARY_WRITE, Stage.FILE_SYNC) else after
            if recovery:
                assert reopened[0] == saved and 'Recover' in reopened[1]
                ok, restored = call('recover', path)
                assert ok and restored[0] == expected_text
                assert restored[2] == expected
                assert restored[3] == digest(Path(str(path)+'.recovery').read_text())
                owned = restored[3]
                # A new recovery writer supersedes the killed writer's token.
                payload.write_text(external)
                assert call('write', path, payload, expected, 1, owned)[0]
                stale_ok, stale = call('write', path, payload, expected, 1, owned)
                assert not stale_ok and 'Recover' in stale[1]
                assert call('recover', path)[1][0] == external
                owned = call('recover', path)[1][3]
                # Fresh recovery ownership allows the next explicit save.
                payload.write_text(final)
                assert call('write', path, payload, expected, 0, owned)[0]
            else:
                assert reopened[0] == expected_text
                assert reopened[2] == digest(expected_text)
                payload.write_text(external)
                assert call('write', path, payload, reopened[2], 0)[0]
                # The stale writer must preserve the intervening saved bytes.
                stale_ok, stale = call('write', path, payload, reopened[2], 0)
                assert not stale_ok and 'External file change' in stale[1]
                assert call('read', path)[1][0] == external
                payload.write_text(final)
                assert call('write', path, payload, digest(external), 0)[0]
            final_ok, final_read = call('read', path)
            assert final_ok and final_read[0] == final and path.read_text() == final
            assert final_read[1] == 'Loaded local file'
            leftovers = len(list(case.glob('*.tmp.*')))
            assert leftovers == int(stage in (Stage.TEMPORARY_WRITE, Stage.FILE_SYNC))
            results.append({'kind':'recovery' if recovery else 'explicit', 'stage':stage.value, 'recovered':'old' if expected_text == before else 'new', 'stale_writer_rejected':True, 'next_save':'complete', 'orphan_temporary_files':leftovers})
print(json.dumps({'process_crash_cases':len(results), 'cases':results}, indent=2))
