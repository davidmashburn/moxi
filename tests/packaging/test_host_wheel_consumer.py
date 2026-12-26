"""Host wheel evidence must be specific to one attempt, after input selection."""

from io import TextIOWrapper
import json
import os
from pathlib import Path
from subprocess import PIPE, CompletedProcess, run as run_child
import sys
from unittest.mock import patch
from zipfile import BadZipFile

import pytest


VALID_IMPORT = json.dumps({
    "isolated_import": "passed", "native_module": "_moxi_host.so",
    "facade_version": "1", "companion_version": "1", "python": sys.version,
    "compiler_in_path": False, "caller_environment_preserved": True,
}).encode("utf-8")


@pytest.fixture
def checker(tmp_path, monkeypatch):
    monkeypatch.syspath_prepend(str(Path(__file__).resolve().parents[2] / "scripts"))
    import check_python_host_wheel as host

    monkeypatch.setattr(host, "ROOT", tmp_path)
    with patch.object(host.venv.EnvBuilder, "create"), patch.object(
        host.subprocess, "run", side_effect=AssertionError("unexpected consumer command")
    ):
        yield host


def invoke(checker, *args):
    with patch.object(sys, "argv", ["check", *map(str, args)]):
        checker.main()


@pytest.mark.parametrize("phase", ["install", "check", "unset", "custom"])
def test_retry_preserves_only_attempt_local_results(checker, tmp_path, capsys, phase):
    host = tmp_path / "host-1-test.whl"
    host.touch()
    facade = tmp_path / "moxi-1-py3-none-any.whl"
    facade.touch()
    output = tmp_path / "out"
    args = (host, "--artifacts", output)
    ok = CompletedProcess([], 0, VALID_IMPORT, b"")
    bad = CompletedProcess([], 1, b"", b"current stderr\n")

    def run_success():
        checker.subprocess.run.side_effect = [ok] * 4
        invoke(checker, *args)
        report = Path(json.loads(capsys.readouterr().out)["evidence"])
        assert json.loads(report.read_text())["consumer_environment_variants"] == ["unset", "custom"]
        assert "current stderr" not in report.with_suffix(".log").read_text()
        return report

    with patch.object(checker, "inspect_wheel", side_effect=lambda path: {"wheel": path.name}):
        first = run_success()
        original = first.read_bytes()
        index = ["install", "check", "unset", "custom"].index(phase)
        checker.subprocess.run.side_effect = [ok] * index + [bad]
        with pytest.raises(RuntimeError, match="failed"):
            invoke(checker, *args)
        captured = capsys.readouterr()
        assert not captured.out
        failed, = set(output.iterdir()) - {first.parent}
        assert str(failed) in captured.err
        assert not (failed / "consumer.json").exists()
        log = failed / "consumer.log"
        assert "current stderr" in log.read_text()
        retry = run_success()
        assert len({first.parent, failed, retry.parent}) == 3
        assert first.read_bytes() == original
        assert "current stderr" in log.read_text()


@pytest.mark.parametrize("count", [0, 2])
def test_selection_error_keeps_candidate_link_and_identifies_failure(checker, tmp_path, capsys, count):
    wheels = tmp_path / "dist/python-host/wheels"
    wheels.mkdir(parents=True)
    output = tmp_path / "evidence"
    output.mkdir()
    source = tmp_path / "original"
    source.write_bytes(b"input")
    link = output / "consumer.log"
    link.symlink_to(source)
    tag = f"cp{sys.version_info.major}{sys.version_info.minor}"
    for version in range(count):
        (wheels / f"{checker.DISTRIBUTION}-{version}-{tag}-{tag}-platform.whl").symlink_to(link)
    with pytest.raises(SystemExit) as exc:
        invoke(checker, "--artifacts", output)
    assert exc.value.code == 2
    assert link.is_symlink() and link.read_bytes() == b"input"
    assert [path.read_bytes() for path in wheels.iterdir()] == [b"input"] * count
    assert "expected exactly one" in capsys.readouterr().err
    assert list(output.iterdir()) == [link]


def test_invalid_zip_ignores_looping_old_log(checker, tmp_path, capsys):
    host = tmp_path / "host-1-test.whl"
    host.write_bytes(b"corrupt")
    (tmp_path / "moxi-1-py3-none-any.whl").touch()
    log = tmp_path / "consumer.log"
    log.symlink_to(log.name)
    with pytest.raises(BadZipFile):
        invoke(checker, host, "--artifacts", tmp_path)
    assert log.is_symlink()
    attempt, = tmp_path.glob("attempt-*")
    assert str(attempt) in capsys.readouterr().err
    assert "BadZipFile" in (attempt / "consumer.log").read_text()
    assert not (attempt / "consumer.json").exists()


def test_inputs_through_old_output_names_survive_success(checker, tmp_path, monkeypatch, capsys):
    monkeypatch.chdir(tmp_path)
    wheels = tmp_path / "wheels"
    wheels.mkdir()
    host = tmp_path / "original-1.whl"
    host.write_bytes(b"host")
    (wheels / "host-1-test.whl").symlink_to(host)
    (tmp_path / "consumer.log").symlink_to(wheels, target_is_directory=True)
    facade = tmp_path / "consumer.json"
    facade.write_bytes(b"facade")
    (wheels / "moxi-1-py3-none-any.whl").symlink_to(facade)
    checker.subprocess.run.side_effect = [CompletedProcess([], 0, VALID_IMPORT, b"")] * 4
    with patch.object(checker, "inspect_wheel", return_value={"wheel": host.name}) as inspect:
        invoke(checker, "consumer.log/host-1-test.whl", "--artifacts", ".")
    inspect.assert_called_once_with(host)
    install = checker.subprocess.run.call_args_list[0].args[0]
    assert install[-2:] == [str(facade), str(host)]
    assert Path("consumer.log/host-1-test.whl").read_bytes() == b"host"
    assert Path("consumer.log/moxi-1-py3-none-any.whl").read_bytes() == b"facade"
    assert Path(json.loads(capsys.readouterr().out)["evidence"]).parent.parent == tmp_path


def test_report_publication_failure_does_not_expose_a_pass(checker, tmp_path, capsys):
    host = tmp_path / "host-1-test.whl"
    host.touch()
    facade = tmp_path / "facade.whl"
    facade.touch()
    checker.subprocess.run.side_effect = [CompletedProcess([], 0, VALID_IMPORT, b"")] * 4
    with patch.object(checker, "inspect_wheel", return_value={"wheel": host.name}), patch.object(
        Path, "replace", side_effect=OSError("publication failed")
    ), pytest.raises(OSError, match="publication failed"):
        checker.check_consumer(host, tmp_path, facade)
    attempt, = tmp_path.glob("attempt-*")
    assert not (attempt / "consumer.json").exists()
    assert set(attempt.iterdir()) == {attempt / "consumer.log"}
    assert "publication failed" in (attempt / "consumer.log").read_text()
    assert not capsys.readouterr().out


@pytest.mark.parametrize("missing_host", [True, False])
def test_output_creation_cannot_turn_missing_input_into_directory(checker, tmp_path, missing_host):
    missing = tmp_path / "missing-1-test.whl"
    existing = tmp_path / "existing-1-test.whl"
    existing.touch()
    host, facade = (missing, existing) if missing_host else (existing, missing)
    with pytest.raises(checker.WheelSelectionError):
        checker.check_consumer(host, missing / "out", facade)
    assert not missing.exists()


@pytest.mark.parametrize("missing_host", [True, False])
def test_missing_input_exits_before_evidence_allocation(checker, tmp_path, capsys, missing_host):
    host = tmp_path / "host-1-test.whl"
    facade = tmp_path / "facade.whl"
    missing, existing = (host, facade) if missing_host else (facade, host)
    missing.symlink_to("absent")
    existing.touch()
    output = tmp_path / "new" / "evidence"
    with pytest.raises(SystemExit) as exc:
        invoke(checker, host, "--facade-wheel", facade, "--artifacts", output)
    assert exc.value.code == 2
    captured = capsys.readouterr()
    assert not captured.out and str(missing) in captured.err
    assert not output.parent.exists()
    assert missing.is_symlink() and not missing.exists()


@pytest.mark.parametrize("auto", [True, False])
def test_output_creation_preserves_missing_inferred_facade(checker, tmp_path, auto):
    wheels = tmp_path / "dist/python-host/wheels"
    wheels.mkdir(parents=True)
    tag = f"cp{sys.version_info.major}{sys.version_info.minor}"
    host = wheels / f"{checker.DISTRIBUTION}-1-{tag}-{tag}-platform.whl"
    host.touch()
    missing = wheels / "moxi-1-py3-none-any.whl"
    with pytest.raises(checker.WheelSelectionError):
        checker.check_consumer(None if auto else host, missing / "out", None)
    assert not missing.exists()


def test_broken_output_pipe_cannot_leave_a_passing_attempt(checker, tmp_path, capsys):
    host = tmp_path / "host-1-test.whl"
    host.touch()
    facade = tmp_path / "facade.whl"
    facade.touch()
    checker.subprocess.run.side_effect = [CompletedProcess([], 0, VALID_IMPORT, b"")] * 4
    reader, writer = os.pipe()
    os.close(reader)
    with pytest.raises(BrokenPipeError), os.fdopen(writer, "w") as stream, patch.object(
        sys, "stdout", stream
    ), patch.object(checker, "inspect_wheel", return_value={"wheel": host.name}):
        checker.check_consumer(host, tmp_path, facade)
    attempt, = tmp_path.glob("attempt-*")
    assert str(attempt) in capsys.readouterr().err
    assert set(attempt.iterdir()) == {attempt / "consumer.log"}
    assert "BrokenPipeError" in (attempt / "consumer.log").read_text()


def test_equivalent_output_spelling_preserves_missing_input(checker, tmp_path):
    directory = tmp_path / "caf\u00e9"
    alias = tmp_path / "cafe\u0301"
    directory.mkdir()
    if not alias.exists() or not alias.samefile(directory):
        pytest.skip("volume distinguishes canonically equivalent directory names")
    host = directory / "host-1-test.whl"
    with pytest.raises(checker.WheelSelectionError, match="Cannot access host wheel"):
        checker.check_consumer(host, alias / host.name / "out", None)
    assert not host.exists()


def test_closed_error_pipe_keeps_original_diagnostic(checker, tmp_path):
    host = tmp_path / "host-1-test.whl"
    host.write_bytes(b"invalid")
    (tmp_path / "moxi-1-py3-none-any.whl").touch()
    reader, writer = os.pipe()
    os.close(reader)
    pipe = TextIOWrapper(os.fdopen(writer, "wb", buffering=0), write_through=True)
    with pipe, patch.object(sys, "stderr", pipe):
        with pytest.raises(BadZipFile):
            checker.check_consumer(host, tmp_path, None)
    attempt, = tmp_path.glob("attempt-*")
    assert set(attempt.iterdir()) == {attempt / "consumer.log"}
    assert "BadZipFile" in (attempt / "consumer.log").read_text()


def test_selection_status_survives_interpreter_shutdown_with_closed_stderr(tmp_path):
    import subprocess

    script = Path(__file__).resolve().parents[2] / "scripts/check_python_host_wheel.py"
    facade = tmp_path / "facade.whl"
    facade.touch()
    output = tmp_path / "evidence"
    reader, writer = os.pipe()
    os.close(reader)
    with os.fdopen(writer, "wb") as pipe:
        result = subprocess.run(
            [sys.executable, "-B", script, tmp_path / "missing.whl",
             "--facade-wheel", facade, "--artifacts", output],
            stdout=subprocess.PIPE, stderr=pipe,
        )
    assert result.returncode == 2
    assert not result.stdout
    assert not output.exists()


@pytest.mark.parametrize("phase", ["bootstrap", "install", "import"])
def test_failure_retains_captured_diagnostics(checker, tmp_path, phase):
    host, facade = tmp_path / "host.whl", tmp_path / "facade.whl"
    host.touch()
    facade.touch()
    output = tmp_path / "attempts"
    if phase == "bootstrap":
        checker.venv.EnvBuilder.create.side_effect = checker.subprocess.CalledProcessError(
            1, ["ensurepip"], output=b"bootstrap-detail\xff", stderr=b"stderr-detail"
        )
        expected = checker.subprocess.CalledProcessError
    else:
        def run(args, **kwargs):
            if ("-c" in args) == (phase == "import"):
                return run_child(
                    [sys.executable, "-I", "-c",
                     r"import os, sys; os.write(2, b'child-detail\xff'); sys.exit(1)"],
                    **kwargs,
                )
            return CompletedProcess(args, 0, b"", b"")

        checker.subprocess.run.side_effect = run
        expected = RuntimeError
    with patch.object(checker, "inspect_wheel", return_value={}), pytest.raises(expected):
        checker.check_consumer(host, output, facade)
    attempt, = output.iterdir()
    assert not (attempt / "consumer.json").exists()
    log = (attempt / "consumer.log").read_text(encoding="utf-8")
    if phase == "bootstrap":
        assert r"bootstrap-detail\xff" in log and "stderr-detail" in log
    else:
        assert r"child-detail\xff" in log


@pytest.mark.parametrize("variant", ["unset", "custom"])
@pytest.mark.parametrize("invalid", [
    VALID_IMPORT.replace(b"_moxi_host.so", bytes((92, 255))),
    b'{"isolated_import":"failed"}',
    b'{}',
    VALID_IMPORT.replace(b"_moxi_host.so", b"different.so"),
    VALID_IMPORT.replace(b"false", b"true"),
    b'not JSON',
    b'',
])
def test_invalid_import_output_is_logged_but_never_published(
    checker, tmp_path, capsys, variant, invalid
):
    host, facade = tmp_path / "host.whl", tmp_path / "facade.whl"
    host.touch()
    facade.touch()

    def run(args, **kwargs):
        custom = "MOJO_PYTHON_LIBRARY" in kwargs["env"]
        data = invalid if "-c" in args and custom == (variant == "custom") else VALID_IMPORT
        return run_child([sys.executable, "-I", "-c", f"import os; os.write(1, {data!r})"], **kwargs)

    checker.subprocess.run.side_effect = run
    with patch.object(checker, "inspect_wheel", return_value={"wheel": host.name}):
        error = UnicodeDecodeError if b"\xff" in invalid else ValueError
        with pytest.raises(error):
            checker.check_consumer(host, tmp_path, facade)
    attempt, = tmp_path.glob("attempt-*")
    assert set(attempt.iterdir()) == {attempt / "consumer.log"}
    assert invalid.decode("utf-8", errors="backslashreplace") in (attempt / "consumer.log").read_text()
    assert not capsys.readouterr().out


def test_selection_status_survives_file_size_limit_on_stderr(tmp_path):
    pytest.importorskip("resource")
    script = Path(__file__).resolve().parents[2] / "scripts/check_python_host_wheel.py"
    wrapper = """
import os, resource, sys
resource.setrlimit(resource.RLIMIT_FSIZE, (0, 0))
os.execv(sys.executable, [sys.executable, "-B", *sys.argv[1:]])
"""
    output = tmp_path / "attempts"
    with (tmp_path / "stderr").open("wb") as stderr:
        result = run_child(
            [sys.executable, "-B", "-c", wrapper, script, tmp_path / "missing-1-test.whl",
             "--artifacts", output],
            stdout=PIPE, stderr=stderr,
        )
    assert result.returncode == 2
    assert not result.stdout and not output.exists()
