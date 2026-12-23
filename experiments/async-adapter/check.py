"""Run from the locked Mojo environment. A printed trace alone cannot prove exit."""

import contextlib
import socket
import subprocess
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
WAVES = 8
INNER_WAVES = 3
JOBS_PER_WAVE = 9
JOBS = JOBS_PER_WAVE * INNER_WAVES
DISCARD = "discard"
SHUTDOWN = "shutdown"
JOIN_LIMIT_NS = 1_000_000_000
RELEASE_LIMIT_NS = 2_000_000_000


def check(binary):
    result = subprocess.run(
        [binary], text=True, stdout=subprocess.PIPE, timeout=10, check=True
    )
    print(result.stdout, end="")
    before, after = result.stdout.split("Native AsyncRT\n")
    baseline = before.splitlines()
    native = after.splitlines()
    if baseline[1:-1] != native[:-2]:
        raise RuntimeError("Delivery traces differ")
    if native[-1] != "Joined AsyncRT jobs: 7":
        raise RuntimeError("Missing job joins")
    if int(native[-2].split()[-1]) < int(baseline[-1].split()[-1]) + 7:
        raise RuntimeError("Expected a gated frame for each job")
    return baseline[1:-1], int(baseline[-1].split()[-1])


def check_sockets(binary, expected, baseline_frames):
    """Each child gets fresh local sockets. No timeout is installed on recv."""
    maxima = {DISCARD: 0, SHUTDOWN: 0}
    for wave in range(WAVES):
        # Alternate order; these observations establish liveness, not throughput.
        modes = (DISCARD, SHUTDOWN) if wave % 2 == 0 else (SHUTDOWN, DISCARD)
        for mode in modes:
            with contextlib.ExitStack() as stack:
                descriptors = []
                for _ in range(JOBS):
                    reader, peer = socket.socketpair()
                    stack.enter_context(reader)
                    stack.enter_context(peer)
                    descriptors.extend((reader.fileno(), peer.fileno()))
                result = subprocess.run(
                    [binary, mode, *map(str, descriptors)],
                    pass_fds=descriptors,
                    text=True,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    timeout=10,
                    check=False,
                )
                if result.returncode:
                    raise RuntimeError(f"Socket child failed ({mode}):\n{result.stdout}{result.stderr}")
            lines = result.stdout.splitlines()
            block_size = len(expected) + 2
            for inner in range(INNER_WAVES):
                block = lines[inner * block_size:(inner + 1) * block_size]
                if block[: len(expected)] != expected:
                    raise RuntimeError("Socket driver changed the public delivery trace")
                if int(block[-2].split(": ")[-1]) < baseline_frames + 7:
                    raise RuntimeError("Frames did not run while socket reads were blocked")
                if block[-1] != "Unrelated sibling delivered after owner transport cancellation":
                    raise RuntimeError("Missing unrelated sibling completion")
            fields = {}
            for line in lines[len(expected):]:
                if ": " in line:
                    key, value = line.rsplit(": ", 1)
                    fields[key] = int(value)
            if fields.get("Joined socket jobs") != JOBS:
                raise RuntimeError("Socket jobs were not all joined")
            if fields.get("Joined socket waves") != INNER_WAVES:
                raise RuntimeError("Socket waves were not joined within one runtime")
            expected_shutdown = 5 * INNER_WAVES if mode == SHUTDOWN else 0
            expected_blocked = 5 * INNER_WAVES if mode == DISCARD else 0
            if fields.get("Shutdown reads") != expected_shutdown:
                raise RuntimeError("Missing shutdown after a retired request")
            if fields.get("Discard reads remained blocked") != expected_blocked:
                raise RuntimeError("Discard control did not expose blocked reads")
            if not 0 <= fields["Join nanoseconds"] < JOIN_LIMIT_NS:
                raise RuntimeError("Socket group joins exceeded their bound")
            release = fields["Maximum release nanoseconds"]
            if not 0 <= release < RELEASE_LIMIT_NS:
                raise RuntimeError("Socket release exceeded its bound")
            maxima[mode] = max(maxima[mode], release)
            print(f"Socket wave {wave + 1} {mode}: {fields}")
    print(f"Socket waves passed: {WAVES} children x {INNER_WAVES} waves per mode; maximum release ns: {maxima}")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        binary = Path(tmp) / "adapter"
        subprocess.run(
            ["mojo", "build", "-I", ROOT / "src", HERE / "adapter.mojo", "-o", binary],
            check=True,
        )
        expected, baseline_frames = check(binary)
        transport = Path(tmp) / "socket-adapter"
        subprocess.run(
            ["mojo", "build", "-I", ROOT / "src", HERE / "socket_adapter.mojo", "-o", transport],
            check=True,
        )
        check_sockets(transport, expected, baseline_frames)
