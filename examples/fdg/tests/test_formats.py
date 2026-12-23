"""CLI failures, real artifacts and recovery, without a display."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

binary = Path(sys.argv[1]).resolve()
fixture = Path(__file__).parent / "fixtures/export.json"
with tempfile.TemporaryDirectory(prefix="moxi-p06-formats-") as tmp:
    root = Path(tmp)
    for suffix, signature in [("svg", b"<svg"), ("png", b"\x89PNG"), ("pdf", b"%PDF")]:
        output = root / ("space ' quote ; graph."+suffix)
        subprocess.run([binary, fixture, "--export", output], check=True, capture_output=True, timeout=30)
        assert output.read_bytes().startswith(signature)
        # The sibling temporary file must fit even when the destination
        # already uses the filesystem's entire basename allowance.
        name = "g" * (min(os.pathconf(root, "PC_NAME_MAX"), 255) - 4) + "." + suffix
        long_path = root / name
        if suffix != "svg":
            long_path.write_bytes(b"replace me")
        subprocess.run([binary, fixture.resolve(), "--export", name], cwd=root,
                       check=True, capture_output=True, timeout=30)
        assert long_path.read_bytes().startswith(signature)
    target = root / "keep.png"
    target.write_bytes(b"keep-existing-destination")
    env = dict(os.environ, MOXI_FDG_RSVG=str(root / "missing-converter"))
    result = subprocess.run([binary, fixture, "--export", target], env=env, capture_output=True, timeout=30)
    assert result.returncode != 0 and b"requires rsvg-convert" in result.stderr, result.stderr
    assert target.read_bytes() == b"keep-existing-destination"
    converter = root / "failing converter"
    converter.write_text("#!/bin/sh\nexit 7\n")
    converter.chmod(0o700)
    env["MOXI_FDG_RSVG"] = str(converter)
    result = subprocess.run([binary, fixture, "--export", target], env=env, capture_output=True, timeout=30)
    assert result.returncode != 0 and b"rsvg-convert failed" in result.stderr
    assert target.read_bytes() == b"keep-existing-destination"
    converter.write_text("#!/bin/sh\nexit 0\n")
    result = subprocess.run([binary, fixture, "--export", target], env=env, capture_output=True, timeout=30)
    assert result.returncode != 0 and b"rsvg-convert failed" in result.stderr
    assert target.read_bytes() == b"keep-existing-destination"
    # A zero exit status plus a signature does not prove conversion completed.
    # Use real outputs cut at two points as well as signature-only impostors.
    converter.write_text('#!/bin/sh\ncat "$0.payload" > "$8"\n')
    payload_path = converter.with_name(converter.name + ".payload")
    for suffix, header in [("png", b"\x89PNG\r\n\x1a\n"), ("pdf", b"%PDF-1.5\n")]:
        valid = (root / ("space ' quote ; graph." + suffix)).read_bytes()
        target = root / ("keep." + suffix)
        for payload in (header, valid[:len(valid) // 2], valid[:-12]):
            target.write_bytes(b"keep-existing-destination")
            payload_path.write_bytes(payload)
            result = subprocess.run([binary, fixture, "--export", target], env=env,
                                    capture_output=True, timeout=30)
            assert result.returncode != 0 and b"rsvg-convert failed" in result.stderr
            assert target.read_bytes() == b"keep-existing-destination"
            assert not list(root.glob(".tmp.*"))
            subprocess.run([binary, fixture, "--export", target], check=True,
                           capture_output=True, timeout=30)
            assert target.read_bytes().startswith(header[:5])
    target = root / "keep.png"
    assert not list(root.glob(".tmp.*"))
    result = subprocess.run([binary, fixture, "--export", root / "unsupported.jpg"], capture_output=True, timeout=30)
    assert result.returncode != 0 and b"Unsupported export format" in result.stderr
    assert not (root / "unsupported.jpg").exists()
    subprocess.run([binary, fixture, "--export", target], check=True, capture_output=True, timeout=30)
    assert target.read_bytes().startswith(b"\x89PNG")
    # Real production cap is retained; these are deliberately oversized inputs.
    for count, edges, diagnostic in [(257,0,b"256 nodes"),(256,1025,b"1024 links")]:
        graph = {"nodes":[{"id":str(i)} for i in range(count)],
                 "links":[{"source":"0","target":"1"} for _ in range(edges)]}
        result = subprocess.run([binary,"/dev/stdin","--export",root/"limit.svg"],
                                input=json.dumps(graph).encode(), capture_output=True, timeout=30)
        assert result.returncode != 0 and diagnostic in result.stderr, result.stderr
print("PASS: PNG/PDF signatures, Unicode/space paths, truncated-output rejection, optional exporter failure, atomic destination preservation, recovery, production caps")
