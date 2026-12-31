#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_dir"

tests=(
  tests/smoke.mojo
  tests/layout.mojo
  tests/box_layout.mojo
  tests/collection_layout.mojo
  tests/overlay_layout.mojo
  tests/content_layout.mojo
  tests/content_layout_view.mojo
  tests/layout_primitives.mojo
  tests/authoring.mojo
  examples/authoring/check.mojo
  examples/authoring/workspace_check.mojo
  examples/authoring/draft_revert_check.mojo
  tests/component.mojo
  tests/json_string.mojo
  tests/event_loop.mojo
  tests/session_file.mojo
  tests/app_session.mojo
  tests/history.mojo
  tests/automatic_history.mojo
  tests/not_implemented.mojo
  tests/counter.mojo
  tests/form.mojo
  tests/headless.mojo
  tests/alignment.mojo
  tests/nested.mojo
  tests/measurement.mojo
  tests/wx_style.mojo
  tests/wx_advanced.mojo
  tests/workbench_data.mojo
  tests/data_workbench.mojo
  tests/demo_browser.mojo
  tests/demo_authoring.mojo
  tests/demo_activation.mojo
  tests/demo_walkthrough.mojo
  tests/fractal.mojo
  tests/fractal_numerics.mojo
  tests/diff.mojo
  tests/constraints.mojo
  tests/paint_index.mojo
  tests/animation.mojo
  tests/frame_driver.mojo
  tests/frame_packet.mojo
  tests/event_replay.mojo
  tests/wrapped.mojo
  tests/composed.mojo
  tests/clipping.mojo
  tests/capability.mojo
  tests/controls.mojo
  tests/multi_caret.mojo
  tests/extended_controls.mojo
  tests/backend.mojo
  tests/platform.mojo
  tests/platform_adapters.mojo
  tests/host_contract.mojo
  tests/native_widgets.mojo
  tests/virtual_view.mojo
  tests/targets.mojo
  tests/svg.mojo
  tests/performance.mojo
  tests/virtualization.mojo
  tests/execution.mojo
  tests/api_lanes.mojo
  tests/plotting.mojo
  tests/plot_render.mojo
  tests/plot_data.mojo
  tests/plot_spec.mojo
  tests/plot_runtime.mojo
  tests/plot_axis_order.mojo
  tests/plot_view.mojo
  tests/plot_statistics.mojo
  tests/plot_tricontour.mojo
  tests/plot_contour_precision.mojo
  tests/plot_wave_b.mojo
  tests/marimekko_extents.mojo
  tests/funnel_software.mojo
  tests/plot_selection.mojo
  tests/metal_contract.mojo
  tests/text_layout.mojo
  tests/text_shaping.mojo
  tests/text_boundary.mojo
  tests/text_conformance.mojo
  tests/resources_scene.mojo
  tests/reactivity_tasks.mojo
  tests/request_adapter.mojo
  tests/request_scope_retention.mojo
  tests/input_routing.mojo
  tests/control_state.mojo
  tests/interaction_foundation.mojo
  tests/reorder_interaction.mojo
  tests/interaction_showcase.mojo
  tests/catalog_state.mojo
  tests/style_theme.mojo
  tests/tokens_recipes.mojo
  tests/widget_catalog.mojo
  tests/accessibility_contract.mojo
  tests/scene_renderer.mojo
  tests/scene_typed_contract.mojo
  tests/canvas_renderer.mojo
  tests/host_scene_canvas_geometry.mojo
  tests/canvas_scene_parity.mojo
  tests/property_contracts.mojo
  tests/action_dispatch.mojo
  tests/scroll_app.mojo
  tests/windowing.mojo
  tests/conversation.mojo
  tests/scenarios.mojo
)

bash tests/desktop_capabilities.sh

for test_file in "${tests[@]}"; do
  echo "==> $test_file"
  mojo run -I src "$test_file"
done

mojo run -I src -I examples tests/gearbox_native.mojo
mojo run -I src -I examples tests/signal_resize.mojo
mojo run -I src -I examples tests/editable_lesson.mojo

# The generated fixture driver reaches the compact-pyramid resize assertions.
PYTHONPATH=python python3 scripts/wave_a/verify.py dist/wave-a-check --mojo-only

echo "Moxi test suite passed (${#tests[@]} files plus the native gearbox, editable lesson and Wave A fixtures)"
