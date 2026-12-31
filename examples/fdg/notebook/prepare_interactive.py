#!/usr/bin/env python3
"""Compile a locally instrumented P01 ABI, without modifying its source."""
import hashlib
import json
import os
from pathlib import Path
import subprocess

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
DIST = HERE.parent / "dist/interactive"
P01 = ROOT / "experiments/browser-moxi"


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f"Expected one source anchor: {old}")
    return text.replace(old, new)


def main():
    DIST.mkdir(parents=True, exist_ok=True)
    source = (P01 / "browser.mojo").read_text()
    # Time the real adapter dispatch, including invalidation, only on ticks.
    source = replace_once(source, "    return dispatch(ptr[], event)", """    if kind == FRAME_TICK_KIND:
        external_call["moxi_phase", NoneType](Int32(3))
    var result = dispatch(ptr[], event)
    if kind == FRAME_TICK_KIND:
        external_call["moxi_phase", NoneType](Int32(4))
    return result""")
    for phase, statement in enumerate((
        "var controls = project(ptr[].app)",
        "var renderer = SvgSceneRenderer",
        "var markup = svg.as_c_string_span()",
    )):
        anchor = "        " + statement
        source = replace_once(source, anchor, f'        external_call["moxi_phase", NoneType](Int32({phase}))\n{anchor}')
    # As in P01 build.sh, Mojo requires @export in the entry module.
    fdg = P01 / "fdg"
    (DIST / "browser.mojo").write_text(source + (fdg / "exports.mojo").read_text())

    # Both the static Node fallback and anywidget's blob URL need self-contained
    # modules. Inline the same graph validation/transfer and allocator as P01.
    runtime = (P01 / "runtime.mjs").read_text()
    allocator = ROOT / "native/hosts/web-shared/memory64.mjs"
    runtime = replace_once(
        runtime, "import {GraphLimits, graphTransfer, validateGraph} from './fdg/input.mjs';",
        (fdg / "input.mjs").read_text().replace("export ", ""),
    )
    runtime = replace_once(runtime, " from './fdg/input.mjs';", ";")
    runtime = replace_once(
        runtime, "import {createMemory64Allocator, supportsMemory64} from '../../native/hosts/web-shared/memory64.mjs';",
        allocator.read_text().replace("export ", ""),
    )
    runtime = replace_once(runtime, 'memory64 = supportsMemory64()', 'memory64 = supportsMemory64(), observe = () => {}')
    runtime = replace_once(runtime, '  const env = {', '  const env = {\n    moxi_phase: observe,')
    (DIST / "runtime.mjs").write_text(runtime)
    adapter = replace_once(
        (HERE / "interactive.mjs").read_text(),
        'import {instantiateMoxi, EventKind, Control, AppField, NodeField} from "./runtime.mjs";', '',
    )
    (DIST / "widget.mjs").write_text(runtime + '\n' + adapter)
    manifest = Path(os.environ.get("MOXI_PIXI_MANIFEST", ROOT / "pixi.toml"))
    toolchain = os.environ.get("MOXI_TOOLCHAIN_BIN")
    mojo = [str(Path(toolchain) / "mojo")] if toolchain else ["pixi", "run", "--manifest-path", str(manifest), "mojo"]
    lld = (Path(toolchain) if toolchain else manifest.parent / ".pixi/envs/default/bin") / "lld"
    versions = {
        "mojo": subprocess.check_output([*mojo, "--version"], text=True).strip(),
        "clang": subprocess.check_output(["clang", "--version"], text=True).splitlines()[0],
        "lld": subprocess.check_output([str(lld), "-flavor", "wasm", "--version"], text=True).strip(),
    }
    required = {"mojo": "Mojo 1.1.0 (8189361e)", "clang": "Apple clang version 21.0.0 (clang-2100.3.34.2)", "lld": "LLD 24.0.0"}
    for tool, expected in required.items():
        if expected not in versions[tool]:
            raise RuntimeError(f"Unvalidated {tool}: {versions[tool]}")
    def run(*args):
        subprocess.run(list(map(str, args)), check=True, cwd=ROOT)
    run(*mojo, "build", DIST / "browser.mojo", "-I", P01, "-I", fdg, "-I", ROOT / "src", "-I", HERE.parent / "src", "--emit", "llvm", "-o", DIST / "browser.ll")
    run("python3", ROOT / "native/hosts/web-shared/retarget.py", DIST / "browser.ll")
    run("clang", "-target", "wasm64-unknown-unknown", "-c", "-O2", DIST / "browser.portable.ll", "-o", DIST / "browser.o")
    exports = [
        "moxi_create", "moxi_destroy", "moxi_event", "moxi_resize", "moxi_render",
        "moxi_status", "moxi_abi_version", "moxi_capabilities", "__heap_base",
        "moxi_set_graph_tools", "moxi_inspect",
    ]
    run(lld, "-flavor", "wasm", "-mwasm64", "--no-entry", *[f"--export={x}" for x in exports], "--allow-undefined", "--max-memory=67108864", DIST / "browser.o", "-o", DIST / "browser.wasm")
    sources = [
        *sorted((ROOT / "src").rglob("*.mojo")),
        *sorted((HERE.parent / "src").rglob("*.mojo")),
        P01 / "browser.mojo", P01 / "support.mojo", fdg / "adapter.mojo",
        fdg / "exports.mojo", fdg / "input.mjs", P01 / "runtime.mjs", allocator,
        ROOT / "native/hosts/web-shared/retarget.py", Path(__file__), HERE / "interactive.mjs",
    ]

    def sha256(path):
        return hashlib.sha256(path.read_bytes()).hexdigest()

    build = dict(
        versions=versions,
        source_hashes={str(p.relative_to(ROOT)): sha256(p) for p in sources},
        wasm_sha256=sha256(DIST / "browser.wasm"),
        module_hashes={name: sha256(DIST / name) for name in ("runtime.mjs", "widget.mjs")},
    )
    (DIST / "build.json").write_text(json.dumps(build, indent=2) + '\n')
    print("Built instrumented real Moxi widget", flush=True)


if __name__ == "__main__":
    main()
