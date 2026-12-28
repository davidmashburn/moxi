#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_dir"

# shellcheck source=ios_app_registry.sh
source "$(dirname "$0")/ios_app_registry.sh"

python3 scripts/check_app_boundary.py
python3 -m unittest discover -s tests -p test_app_boundary.py

# Inspect the actual registry, including nested/shared model source paths.
python3 - <<'PY'
from pathlib import Path
import re

catalog = Path("src/moxi_demo/demo_entry.mojo").read_text()
entries = re.findall(r'^\s*"([^"\n]+\.mojo)",\n\s*"([^"\n]+)",', catalog, re.MULTILINE)
assert len(entries) == catalog.count("self.entries.append(DemoEntry("), "unrecognized catalog entry"
manifest = Path("pixi.toml").read_text()
for source, task in entries:
    assert Path(source).is_file(), f"demo catalog references missing source: {source}"
    assert re.search(rf"^{re.escape(task)}\s*=", manifest, re.MULTILINE), f"missing catalog task: {task}"
print(f"Moxi demo catalog check passed ({len(entries)} sources and tasks)")
PY

python3 - <<'PY'
from pathlib import Path
import re
import subprocess

repo = Path(".")
catalog = (repo / "src/moxi_demo/demo_entry.mojo").read_text()
tasks = re.findall(r'^\s*"([^"\n]+\.mojo)",\n\s*"([^"\n]+)",', catalog, re.MULTILINE)
assert len(tasks) == 28, f"expected 28 catalog tasks, found {len(tasks)}"

registry_sh = repo / "scripts/ios_app_registry.sh"
resolve = subprocess.run(
    ["bash", "-c", f"source {registry_sh} && ios_app_all_ids"],
    capture_output=True,
    text=True,
    check=True,
)
all_ids = resolve.stdout.split()
assert len(all_ids) == 31, f"expected 31 portable app ids, found {len(all_ids)}"
assert len(set(all_ids)) == len(all_ids), "duplicate portable app ids in registry"

legacy = subprocess.run(
    ["bash", "-c", f"source {registry_sh} && ios_app_legacy_only_ids"],
    capture_output=True,
    text=True,
    check=True,
).stdout.split()
assert legacy == ["spring", "counter", "vector-editor"], legacy

bundle_ids: dict[str, str] = {}
for app_id in all_ids:
    proc = subprocess.run(
        ["bash", "-c", f"source {registry_sh} && ios_app_resolve_metadata {app_id} && printf %s \"$MOXI_IOS_BUNDLE_ID\""],
        capture_output=True,
        text=True,
        check=True,
    )
    bid = proc.stdout.strip()
    if bid in bundle_ids.values():
        other = next(k for k, v in bundle_ids.items() if v == bid)
        raise SystemExit(f"duplicate bundle id {bid} for {app_id} and {other}")
    bundle_ids[app_id] = bid

mapped: dict[str, str] = {}
catalog_ios: set[str] = set()
for _source, task in tasks:
    proc = subprocess.run(
        ["bash", "-c", f"source {registry_sh} && ios_app_id_for_catalog_task {task}"],
        capture_output=True,
        text=True,
        check=True,
    )
    ios_id = proc.stdout.strip()
    if task in mapped:
        raise SystemExit(f"duplicate catalog task {task}")
    mapped[task] = ios_id
    catalog_ios.add(ios_id)
    entry = repo / "examples/mobile" / ios_id / "application.mojo"
    assert entry.is_file(), f"catalog {task} -> {ios_id} missing {entry}"

expected_catalog = {
    "counter-demo": "authoring-counter",
    "metal-window-demo": "ripple",
    "live-script-demo": "editable-showcase",
}
for task, ios_id in expected_catalog.items():
    assert mapped[task] == ios_id, f"{task}: expected {ios_id}, got {mapped.get(task)}"

mobile_dirs = sorted(p.name for p in (repo / "examples/mobile").iterdir() if p.is_dir() and (p / "application.mojo").is_file())
registry_set = set(all_ids)
mobile_set = set(mobile_dirs)
if mobile_set != registry_set:
    missing = registry_set - mobile_set
    extra = mobile_set - registry_set
    raise SystemExit(f"mobile dirs mismatch registry; missing={sorted(missing)} extra={sorted(extra)}")

expected_all = catalog_ios | set(legacy)
if expected_all != registry_set:
    raise SystemExit(
        f"registry ids != catalog union legacy; only_catalog={sorted(catalog_ios - registry_set)} "
        f"only_registry={sorted(registry_set - expected_all)}"
    )

print(
    f"Moxi catalog ↔ portable registry check passed "
    f"({len(tasks)} catalog entries, {len(legacy)} legacy-only, {len(all_ids)} builds)"
)
PY