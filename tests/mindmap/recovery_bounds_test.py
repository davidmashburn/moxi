"""Native storage boundary regression; pass the portable storage shared library.

Usage: python3 tests/mindmap/recovery_bounds_test.py LIBRARY [SCRATCH_PARENT]
No Mojo compiler, UI, or existing user document is needed. The library itself
must first be built from storage.cpp and posix_versioned_files.cpp with the project's normal libxml2 linkage.
"""
import ctypes as c
import hashlib
from pathlib import Path
import sys
import tempfile

MAX_BYTES = 8 * 1024 * 1024
MAX_TEXT = 64 * 1024
PAYLOAD, REPORT, DIGEST, SNAPSHOT = range(4)
RECOVERY_PREFIX = b"MOXI-RECOVERY\t1\t"


def native_payload():
    """A legal ASCII root and 128 children, encoded to exactly the native cap."""
    rows = [["T", "1", "-1", "1", "0", "0", "0", "R", "", "", "", ""]]
    for topic in range(2, 130):
        rows.append(["T", str(topic), "1", "1", "0", "0", "0", "x", "a" * MAX_TEXT, "", "", ""])

    def encode():
        return ("MOXI-MINDMAP\t1\t1\t130\t0\n" + "".join("\t".join(row) + "\n" for row in rows)).encode("ascii")

    excess = len(encode()) - MAX_BYTES
    assert 0 < excess < MAX_TEXT
    rows[-1][8] = rows[-1][8][:-excess]
    result = encode()
    assert len(result) == MAX_BYTES
    return result


def main():
    if not __debug__:
        raise RuntimeError("Run recovery checks with assertions enabled")
    lib = c.CDLL(sys.argv[1])
    arguments = {
        "read": [c.c_char_p], "destination": [c.c_char_p], "import": [c.c_char_p],
        "recover": [c.c_char_p], "write": [c.c_char_p] * 3 + [c.c_int],
        "write_checked": [c.c_char_p] * 3 + [c.c_int, c.c_char_p],
    }
    for name, args in arguments.items():
        function = getattr(lib, "moxi_mm_" + name)
        function.argtypes, function.restype = args, c.c_uint64
    for name, args, result in (
        ("result_ok", [c.c_uint64], c.c_int),
        ("result_length", [c.c_uint64, c.c_int], c.c_int),
        ("result_codepoint", [c.c_uint64, c.c_int, c.c_int], c.c_int),
        ("result_free", [c.c_uint64], None),
    ):
        function = getattr(lib, "moxi_mm_" + name)
        function.argtypes, function.restype = args, result

    def call(name, *args, payload=None):
        handle = getattr(lib, "moxi_mm_" + name)(*[value.encode() if isinstance(value, str) else value for value in args])
        try:
            ok = bool(lib.moxi_mm_result_ok(handle))
            fields = ["".join(chr(lib.moxi_mm_result_codepoint(handle, field, offset))
                              for offset in range(lib.moxi_mm_result_length(handle, field)))
                      for field in (REPORT, DIGEST, SNAPSHOT)]
            if payload is not None:
                assert ok, fields
                # The fixture is ASCII: compare every returned scalar, avoiding
                # a second 8-MiB Python string and any sampled-identity shortcut.
                assert lib.moxi_mm_result_length(handle, PAYLOAD) == len(payload)
                for offset, value in enumerate(payload):
                    assert lib.moxi_mm_result_codepoint(handle, PAYLOAD, offset) == value, offset
            elif not ok:
                assert lib.moxi_mm_result_length(handle, PAYLOAD) == 0
            return ok, fields
        finally:
            lib.moxi_mm_result_free(handle)

    body = native_payload()
    changed = body.replace(b"\tR\t", b"\tS\t", 1)
    newer = changed.replace(b"\tS\t", b"\tU\t", 1)
    assert body != changed != newer and len(changed) == len(newer) == MAX_BYTES
    parent = sys.argv[2] if len(sys.argv) > 2 else None
    with tempfile.TemporaryDirectory(prefix="moxi-recovery-bounds-", dir=parent) as temp:
        saved = Path(temp) / "saved.moxi"
        sidecar = Path(str(saved) + ".recovery")
        ok, fields = call("write", str(saved), body, "absent", 0)
        assert ok and saved.read_bytes() == body, fields
        digest = fields[1]
        assert digest == hashlib.sha256(body).hexdigest()
        prefix = RECOVERY_PREFIX + digest.encode() + b"\n"
        assert len(prefix) == 81
        ok, fields = call("write", str(saved), changed, digest, 1)
        assert ok and saved.read_bytes() == body, fields
        assert sidecar.read_bytes() == prefix + changed
        snapshot = fields[2]
        assert snapshot == hashlib.sha256(prefix + changed).hexdigest()
        ok, fields = call("read", str(saved))
        assert ok and "Recover" in fields[0] and fields[1] == digest, fields
        for recovery in (0, 1):
            assert not call("write", str(saved), newer, digest, recovery)[0]
            assert saved.read_bytes() == body and sidecar.read_bytes() == prefix + changed
        ok, fields = call("write_checked", str(saved), newer, digest, 1, snapshot)
        assert ok and fields[1] == digest, fields
        snapshot = fields[2]
        assert sidecar.read_bytes() == prefix + newer
        ok, fields = call("recover", str(saved), payload=newer)
        assert ok and fields[1:] == [digest, snapshot], fields
        ok, fields = call("write_checked", str(saved), newer, digest, 0, snapshot)
        assert ok and saved.read_bytes() == newer, fields
        digest = fields[1]
        assert not call("recover", str(saved))[0]  # stale base remains rejected

        # A removed base leaves a longer saved-revision header. This stale
        # snapshot must not prevent a new document being created at its path.
        saved.unlink()
        ok, fields = call("write", str(saved), newer, "absent", 0)
        assert ok and saved.read_bytes() == newer and fields[1] == digest, fields
        assert sidecar.read_bytes() == prefix + newer

        draft = Path(temp) / "draft.moxi"
        draft_sidecar = Path(str(draft) + ".recovery")
        absent_prefix = RECOVERY_PREFIX + b"absent\n"
        assert len(absent_prefix) == 23
        ok, fields = call("write", str(draft), changed, "absent", 1)
        assert ok and not draft.exists(), fields
        assert draft_sidecar.read_bytes() == absent_prefix + changed
        ok, fields = call("recover", str(draft), payload=changed)
        assert ok and fields[1] == "absent", fields

        oversized = body + b"x"
        fresh = Path(temp) / "oversized.moxi"
        for recovery in (0, 1):
            ok, fields = call("write", str(fresh), oversized, "absent", recovery)
            assert not ok and "Output byte limit" in fields[0], fields
            assert not fresh.exists() and not Path(str(fresh) + ".recovery").exists()
        for path, base in ((saved, digest.encode()), (draft, b"absent")):
            prefix = RECOVERY_PREFIX + base + b"\n"
            Path(str(path) + ".recovery").write_bytes(prefix + oversized)
            ok, fields = call("recover", str(path))
            assert not ok and "byte limit" in fields[0], fields
        ok, fields = call("write", str(draft), body, "absent", 0)
        assert not ok and "byte limit" in fields[0] and not draft.exists(), fields
        # A saved-base read cap cannot turn the shorter absent header into a
        # way to smuggle a document larger than the native budget.
        sidecar.write_bytes(absent_prefix + oversized)
        ok, fields = call("recover", str(saved))
        assert not ok and "malformed" in fields[0], fields
        assert saved.read_bytes() == newer
        fresh.write_bytes(oversized)
        for operation in ("read", "destination", "import"):
            ok, fields = call(operation, str(fresh))
            assert not ok and "byte limit" in fields[0], (operation, fields)
    print("PASS exact 8-MiB saved/private recovery, pending ownership, complete payload identity, stale bases, and oversized native/nested rejection")


if __name__ == "__main__":
    main()
