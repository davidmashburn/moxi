"""Probe the event payload cases with existing isolated Mojo toolchains."""

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile


FIXTURES = Path(__file__).resolve().parent
PASSED = "passed"
FAILED = "failed"
UNAVAILABLE = "unavailable"
UNSUPPORTED = "unsupported declaration syntax"
BLOCKED = "blocked by payload probe"
EXPECTED_DIAGNOSTIC = "expected warning and strict rejection"
DRIVER_PARSE_ERROR = ": error: failed to parse the provided Mojo source module"
COMPLETION_ARM = re.compile(
    r"^        # BEGIN COMPLETION ARM\n.*?^        # END COMPLETION ARM\n",
    re.MULTILINE | re.DOTALL,
)


def command(records, args, env, scratch):
    entry = {"argv": [str(arg) for arg in args]}
    records.append(entry)
    try:
        result = subprocess.run(
            args, cwd=scratch, env=env, capture_output=True, text=True,
            errors="replace", timeout=30, check=False,
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        entry.update(exit=None, stdout="", stderr=str(error))
    else:
        entry.update(exit=result.returncode, stdout=result.stdout, stderr=result.stderr)
    return entry


def diagnostics(result, severity):
    return [
        line for line in result["stderr"].splitlines()
        if f": {severity}: " in line and not line.endswith(DRIVER_PARSE_ERROR)
    ]


def unsupported_declaration(result, source):
    if result["exit"] != 1:
        return False
    errors = diagnostics(result, "error")
    first = f"{source}:1:1: error: expressions must not appear at file scope;"
    rest = f"{source}:1:"
    return (
        len(errors) == 2
        and errors[0].startswith(first)
        and errors[1].startswith(rest)
        and errors[1].endswith("error: statements must start at the beginning of a line")
    )


def check_round_trip(build, run, source, expected):
    compiled = build(source)
    if unsupported_declaration(compiled, source):
        return UNSUPPORTED
    if compiled["exit"] != 0:
        return FAILED
    executed = run(compiled["argv"][-1])
    if executed["exit"] == 0 and executed["stdout"] == expected:
        return PASSED
    return FAILED


def check_omitted_match(build, scratch):
    source, count = COMPLETION_ARM.subn("", (FIXTURES / "payload.mojo").read_text())
    if count != 1:
        raise ValueError("expected exactly one marked completion arm")
    omitted = scratch / "omitted_match.mojo"
    omitted.write_text(source)
    match_line = source.splitlines().index("    match payload:") + 1
    diagnostic = "'match' is not exhaustive; missing case for 'completion'"
    warning = build(omitted, strict=False)
    rejection = build(omitted)
    return (
        EXPECTED_DIAGNOSTIC
        if warning["exit"] == 0
        and not diagnostics(warning, "error")
        and diagnostics(warning, "warning") == [
            f"{omitted}:{match_line}:5: warning: {diagnostic}"
        ]
        and rejection["exit"] == 1
        and diagnostics(rejection, "error") == [
            f"{omitted}:{match_line}:5: error: {diagnostic}"
        ]
        else FAILED
    )


def probe(executable):
    executable = executable.absolute()
    prefix = executable.parent.parent
    modular_home = prefix / "share" / "max"
    includes = prefix / "lib" / "mojo"
    records = []
    report = {"compiler": str(executable), "commands": records}
    with tempfile.TemporaryDirectory(prefix="trial-", dir=FIXTURES) as temp:
        scratch = Path(temp)
        env = dict(os.environ, HOME=temp, TMPDIR=temp, TMP=temp, TEMP=temp)
        env.update(
            MODULAR_HOME=str(modular_home), XDG_CACHE_HOME=str(scratch / "cache"),
            PATH=f"{executable.parent}{os.pathsep}{env['PATH']}",
        )

        def run(*args):
            return command(records, args, env, scratch)

        version = run(executable, "--version")
        report["build"] = version["stdout"].strip()
        if version["exit"] != 0:
            return dict(report, status=UNAVAILABLE)

        flags = ["-I", str(includes)]

        def build(source, strict=True):
            strict_flags = ["-Werror"] if strict else []
            output = scratch / (source.stem + ("-strict" if strict else "-warning"))
            return run(executable, "build", *flags, *strict_flags, source, "-o", output)

        control = FIXTURES / "control.mojo"
        target = run(executable, "build", *flags, "-Werror", "--print-effective-target", control)
        report["target"] = target["stdout"].strip()
        report["control"] = check_round_trip(build, run, control, "compiler control\n")
        if target["exit"] != 0 or report["control"] != PASSED:
            return dict(report, status=UNAVAILABLE)

        report["enum"] = check_round_trip(build, run, FIXTURES / "enum.mojo", "window\nscheduler\n")
        report["payload"] = check_round_trip(
            build, run, FIXTURES / "payload.mojo",
            "resize 11 -1 640.5 480.25\ncompletion 12 21 31 2 ready 41 4 51\n",
        )
        report["omitted_match"] = (
            check_omitted_match(build, scratch) if report["payload"] == PASSED else BLOCKED
        )
        probes = (report["enum"], report["payload"], report["omitted_match"])
        return dict(report, status=FAILED if FAILED in probes else PASSED)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--locked", type=Path, required=True, help="locked prefix's bin/mojo")
    parser.add_argument("--nightly", type=Path, help="nightly prefix's bin/mojo")
    args = parser.parse_args()
    report = {
        "locked": probe(args.locked),
        "nightly": probe(args.nightly) if args.nightly else {
            "status": UNAVAILABLE, "reason": "no nightly compiler supplied",
        },
    }
    print(json.dumps(report, indent=2))
    selected = ("locked", "nightly") if args.nightly else ("locked",)
    return 0 if all(report[label]["status"] == PASSED for label in selected) else 1


if __name__ == "__main__":
    raise SystemExit(main())
