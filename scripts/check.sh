#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_dir"

python3 scripts/check_app_boundary.py
python3 -m unittest discover -s tests -p 'test_app_boundary.py'
git diff --check
git diff --cached --check
bash -n scripts/package_workbench_app.sh
bash -n scripts/prose_artifact_check.sh
bash scripts/prose_artifact_check.sh
bash -n scripts/workbench_benchmark.sh
bash -n scripts/workbench_soak.sh
bash -n scripts/record_demo.sh
bash -n scripts/core_package_check.sh
bash -n scripts/api_status_check.sh
bash -n scripts/api_ergonomics.sh
bash -n scripts/visual_check.sh
bash -n scripts/browser_check.sh
bash -n scripts/web_package_check.sh
bash -n scripts/benchmark.sh
bash -n scripts/canvas_benchmark.sh
bash -n scripts/scenario_check.sh
bash -n scripts/native_screenshot_check.sh
bash -n scripts/python_check.sh
bash -n scripts/python_package_consumer.sh
bash -n scripts/headless_check.sh
bash -n scripts/public_release_preflight.sh
python3 -m json.tool benchmarks/result-schema.json >/dev/null
python3 -m json.tool benchmarks/contract-schema.json >/dev/null
python3 -m json.tool benchmarks/benchmark-policy.json >/dev/null
python3 -m json.tool tests/native-screenshot-policy.json >/dev/null
pixi run benchmark-policy-check
bash scripts/api_status_check.sh
bash scripts/demo_catalog_check.sh
bash scripts/scenario_check.sh
bash scripts/visual_check.sh
bash scripts/python_check.sh
pixi run python-component-check
pixi run python-graphics-check
bash scripts/headless_check.sh
python3 scripts/dataviz_parity.py
python3 scripts/plot_spec_contract_check.py
python3 scripts/capability_wave_check.py
pixi run demo-walkthrough-build
pixi run data-workbench-build
python3 tests/workbench_artifact_check.py
python3 tests/workbench_release_gate.py
pixi run workbench-export-write
bash scripts/test.sh
bash scripts/native_window_run_check.sh
bash scripts/canvas_benchmark.sh
clang -Wall -Wextra -Werror -fobjc-arc -fmodules \
  -c native/macos_window.m -o native/macos_window.o
clang -Wall -Wextra -Werror -fobjc-arc -fmodules \
  -c native/macos_metal.m -o native/macos_metal.o
clang -Wall -Wextra -Werror -fobjc-arc -fmodules \
  -c native/macos_text.m -o native/macos_text.o
pixi run native-text-parity
pixi run native-paragraph-test
pixi run native-screenshot-check
mojo build -I src -Xlinker native/macos_metal.o \
  -Xlinker -framework -Xlinker Metal -Xlinker -framework -Xlinker QuartzCore \
  -Xlinker -framework -Xlinker Cocoa -Xlinker -framework -Xlinker Foundation \
  tests/metal_scene_lesson.mojo -o dist/moxi-metal-scene-lesson
./dist/moxi-metal-scene-lesson
pixi run native-control-text-alignment
pixi run native-workbench-capacity
pixi run native-custom-rect-equivalence
pixi run native-custom-paint-cache
pixi run native-scoped-custom-paint
pixi run native-accessibility-abi
pixi run native-authoring
pixi run native-demo-authoring
pixi run authoring-counter-build
pixi run authoring-workspace-build
mkdir -p dist
bash scripts/core_package_check.sh
mojo precompile src/moxi -o dist/moxi.mojoc
mojo doc src/moxi -I src -o dist/moxi-api.json
mojo precompile -I src src/moxi_plot -o dist/moxi_plot.mojoc
mojo doc src/moxi_plot -I src -o dist/moxi_plot-api.json
mojo precompile -I src src/moxi_fractal -o dist/moxi_fractal.mojoc
mojo doc src/moxi_fractal -I src -o dist/moxi_fractal-api.json
mojo precompile -I src src/moxi_demo -o dist/moxi_demo.mojoc
mojo doc src/moxi_demo -I src -o dist/moxi_demo-api.json
xmllint --noout docs/wx-style-showcase.svg
xmllint --noout docs/wx-style-advanced.svg
xmllint --noout docs/plot-gallery.svg
xmllint --noout docs/plot-analytics.svg
bash scripts/host_check.sh
bash scripts/harfbuzz_check.sh
bash scripts/live_reload_check.sh

echo "Moxi validation passed"
