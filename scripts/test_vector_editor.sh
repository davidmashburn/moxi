#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
unset SDKROOT DERIVED_FILE_DIR ARCHS IPHONEOS_DEPLOYMENT_TARGET
python3 scripts/check_app_boundary.py
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
# Mojo can elide plain assert checks in release builds. Enable them for every
# contract program. Keep the final C ABI exercise on the shipping configuration.
flags=(-std=c11 -Wall -Wextra -Werror -O2)
cc "${flags[@]}" -D_POSIX_C_SOURCE=200809L -pthread -Inative/hosts tests/android_host_storage.c \
  native/android/hosted/storage.c native/hosts/moxi_ink_{journal,quota}.c -o "$build/android-storage"
"$build/android-storage"
if [[ $(uname -s) == Darwin ]]; then
  cc "${flags[@]}" -Inative/hosts tests/host_preferences.c native/hosts/moxi_host_preferences.c \
    -framework CoreFoundation -o "$build/moxi-test-preferences"
  "$build/moxi-test-preferences"
  cc "${flags[@]}" -Inative/hosts tests/vector_gradient.c native/hosts/moxi_host_scene.c \
    -framework CoreGraphics -o "$build/gradient-host"
  "$build/gradient-host"
fi
cc "${flags[@]}" tests/vector_input_sequence.c -o "$build/input"
"$build/input"
cc "${flags[@]}" tests/vector_ink_commands.c -o "$build/commands"
"$build/commands"
mojo build -D ASSERT=all -I src examples/vector_editor/ordinary_check.mojo -o "$build/ordinary"
"$build/ordinary"
if [[ $(uname -s) == Darwin ]]; then
  if [[ $(uname -m) == arm64 ]] && xcrun --sdk iphonesimulator --show-sdk-path >/dev/null 2>&1; then
    sdk=$(xcrun --sdk macosx --show-sdk-path)
    xcrun --sdk macosx clang -target arm64-apple-ios15.0-macabi \
      -isystem "$sdk/System/iOSSupport/usr/include" \
      -iframework "$sdk/System/iOSSupport/System/Library/Frameworks" \
      -fobjc-arc -fblocks -Wall -Wextra -Werror \
      native/ios/MoxiInkCommands.m tests/vector_ink_commands.m \
      -framework UIKit -framework Foundation -o "$build/keycommands"
    "$build/keycommands"
  fi
  cc "${flags[@]}" -DCGBitmapContextCreate=test_create_bitmap \
    -DCGBitmapContextCreateImage=test_create_snapshot \
    -c native/hosts/moxi_ink_cache.c -o "$build/cache.o"
  cc "${flags[@]}" -DMOXI_TEST_CACHE_ALLOCATION tests/vector_ink_cache.c "$build/cache.o" \
    -framework CoreGraphics -o "$build/cache"
  "$build/cache"
  clang -std=gnu17 -O2 -Wall -Wextra -Werror -fobjc-arc tests/vector_export_stream.m \
    native/ios/MoxiExportStream.m -framework Foundation -o "$build/export"
  "$build/export"
  clang -std=gnu17 -O2 -Wall -Wextra -Werror -fobjc-arc tests/vector_ink_raster.m \
    native/ios/MoxiInkRaster.m -framework Foundation -framework CoreGraphics -framework ImageIO -lz -o "$build/raster"
  "$build/raster"
  clang "${flags[@]}" -DMOXI_INK_JOURNAL_TESTING -c native/hosts/moxi_ink_journal.c -o "$build/log.o"
  clang -O2 -fobjc-arc -fblocks -Wall -Wextra -Werror -DMOXI_INK_LIBRARY_TESTING -DMOXI_INK_JOURNAL_TESTING \
    native/ios/MoxiInkLibrary.m tests/vector_ink_library.m "$build/log.o" -framework Foundation -lz -o "$build/library"
  "$build/library"
  clang -O2 -fobjc-arc -fblocks -Wall -Wextra -Werror \
    tests/vector_ink_journal_host_bench.m native/hosts/moxi_ink_quota.c "$build/log.o" \
    -framework Foundation -framework CoreFoundation -lz -lm -o "$build/reader"
  mkdir "$build/quota-fixtures"
  clang -O2 -fobjc-arc -fblocks -Wall -Wextra -Werror -DMOXI_INK_JOURNAL_TESTING -DNS_BLOCK_ASSERTIONS \
    tests/vector_ink_quota.m native/hosts/moxi_ink_quota.c "$build/log.o" \
    -framework Foundation -framework CoreFoundation -o "$build/quota"
  "$build/quota" "$build/quota-fixtures"
  "$build/reader" 100000
  "$build/reader" 10000 giant
  "$build/reader" 10000 torn
  objc=(-fobjc-arc -fmodules -Wall -Wextra -Werror)
  clang "${objc[@]}" -c native/tests/MoxiSVGImport.m -o "$build/svg_import.o"
  clang "${objc[@]}" tests/vector_svg_import.m "$build/svg_import.o" -framework Foundation -o "$build/xml"
  "$build/xml"
  clang "${objc[@]}" -DMOXI_SVG_IMPORT_NO_MAIN -c tests/vector_svg_import.m -o "$build/svg_test.o"
  mojo build -D ASSERT=all -I src -Xlinker "$build/svg_import.o" -Xlinker "$build/svg_test.o" \
    -Xlinker -framework -Xlinker Foundation tests/vector_editor/svg_import_check.mojo -o "$build/paths"
  "$build/paths"
  if [[ "${MOXI_VECTOR_INKSCAPE:-0}" == 1 ]]; then
    python3 examples/vector_editor/svg_import_validate.py "$build/ordinary" --fixture examples/vector_editor/fixtures/moth.svg --fixture-paths 19
    python3 examples/vector_editor/svg_import_validate.py "$build/ordinary" --fixture examples/vector_editor/fixtures/marigold.svg --fixture-only --fixture-paths 43
  fi
fi
cc "${flags[@]}" -DMOXI_INK_JOURNAL_TESTING tests/vector_ink_journal.c \
  native/hosts/moxi_ink_journal.c -o "$build/journal"
"$build/journal"
cc "${flags[@]}" tests/vector_svg_stream.c -c -o "$build/sink.o"
mojo build -D ASSERT=all -I src tests/vector_editor/svg_stream_check.mojo -Xlinker "$build/sink.o" -o "$build/stream"
"$build/stream"
mojo build -D ASSERT=all -I src tests/vector_editor/drawing_svg_check.mojo -o "$build/drawing_svg"
(cd "$build" && ./drawing_svg)
"$build/drawing_svg" --load examples/vector_editor/fixtures/marigold.ink.svg | grep -Fx 'loaded 43'
python3 tests/editable_pixels_validate.py "$build/drawing_svg" "$build/moxi-drawing-mixed.svg" "$build/moxi-drawing-masks.svg" "$build/moxi-drawing-selections.svg" "$build/moxi-drawing-effects.svg" "$build/moxi-drawing-tones.svg"
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/space_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/selection_set_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/arrange_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/dashes_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/ink_wire_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/packed_copy_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/profile_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/width_detail_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/local_width_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/widths_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/compound_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/knife_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/erase_fill_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/bounds_budget_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/selection_path_history_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/extent_history_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/warp_history_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/pixel_wire_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_overview_cache_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_overview_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/pixel_planes_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/pixel_stroke_history_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/pixel_rgb_history_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_commit_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/pixel_copy_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/mixed_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/svg_image_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/mixed_svg_check.mojo "$build/mixed.svg" "$build/sparse.svg"
python3 tests/mixed_svg_validate.py "$build/mixed.svg" "$build/sparse.svg"
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_temperature_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_balance_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_color_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_mixer_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_exposure_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_color_to_alpha_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/adjustment_view_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/gradient_map_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_lookup_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_removal_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/effect_input_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/effect_history_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/pixel_row_recovery_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/pixel_filter_recovery_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/pixel_lookup_recovery_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/pixel_removal_recovery_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/pixel_prediction_recovery_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_prediction_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_rows_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/mixer_recipe_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/tone_recipe_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/equalize_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/grayscale_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/threshold_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/colorize_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/posterize_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_effects_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/pixel_adjustment_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_channel_extent_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/pixel_flood_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/pixel_gradient_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/pixel_stops_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/clone_layers_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/layer_clone_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/fixed_clone_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/perspective_clone_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_distort_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_guide_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/path_selection_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/selection_trace_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_outline_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_extent_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_warp_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_perspective_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/heal_layers_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/pixel_heal_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/pixel_smudge_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/effect_bake_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/effect_replay_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/effect_copy_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/saved_selection_copy_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/saved_selections_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/mask_brush_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/selection_history_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/mask_paint_history_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_angle_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_nib_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/airbrush_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_flow_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/quick_overlay_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/quick_mask_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/mask_paint_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_rotation_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_scale_gather_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/scale_handles_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/mask_transform_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/mask_history_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/mask_runs_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/pixel_mask_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/pixel_morphology_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/compound_lasso_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/pixel_marquee_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/selection_stroke_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/guide_stroke_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_fade_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/fade_stroke_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_jitter_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/pixel_preset_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_symmetry_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_stamp_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/stamp_color_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/stamp_paint_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/stamp_scanline_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/stamp_stroke_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/captured_texture_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/pixel_brush_check.mojo
python3 tests/deflate_fixtures.py "$build/zlib.bin"
mojo run -D ASSERT=all -I src examples/vector_editor/inflate_check.mojo "$build/zlib.bin"
mojo run -D ASSERT=all -I src tests/vector_editor/zip_writer_check.mojo "$build/stored.zip"
python3 tests/zip_writer_validate.py "$build/stored.zip"
python3 tests/zip_fixtures.py "$build/zip.bin"
mojo run -D ASSERT=all -I src tests/vector_editor/zip_reader_check.mojo "$build/zip.bin"
mojo run -D ASSERT=all -I src tests/vector_editor/ora_stack_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/pixel_composite_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/png_rows_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/ora_manifest_check.mojo
python3 tests/openraster_fixtures.py "$build/ora.bin" "$build/input.ora"
mojo run -D ASSERT=all -I src tests/vector_editor/ora_writer_check.mojo "$build/input.ora" "$build/output.ora"
python3 tests/ora_writer_validate.py "$build/output.ora"
mojo run -D ASSERT=all -I src tests/vector_editor/openraster_check.mojo "$build/ora.bin"
python3 tests/png_fixtures.py "$build/png.bin"
python3 tests/jpeg_fixtures.py "$build/jpeg.bin"
mojo run -D ASSERT=all -I src examples/vector_editor/png_check.mojo "$build/png.bin" "$build/jpeg.bin"
mojo run -D ASSERT=all -I src examples/vector_editor/png_writer_check.mojo "$build/projection.png"
python3 tests/png_writer_validate.py "$build/projection.png"
mojo run -D ASSERT=all -I src tests/vector_editor/png_lines_check.mojo "$build"
python3 tests/png_lines_validate.py "$build"
mojo run -D ASSERT=all -I src tests/vector_editor/ora_preview_check.mojo "$build/merged.png" "$build/thumb.png"
python3 tests/ora_preview_validate.py "$build/merged.png" "$build/thumb.png"
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/mixed_pixels_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/pixel_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/bucket_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/ribbon_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/stamps_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/along_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/lettering_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/spiral_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/arcs_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/drawing_extent_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/camera_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/cut_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/trim_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/behind_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/hit_frame_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/eyedropper_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/blend_panel_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/blend_spine_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/blend_spacing_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/blend_knots_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/blend_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/recent_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/pencil_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/sketch_arc_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/sketch_polygon_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/sketch_shape_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/faces_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/curve_mix_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/boolean_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/contours_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/point_auto_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/point_length_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/points_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/reshape_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/refit_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/paint_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/gradient_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/bend_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/inside_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/transfer_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/layer_order_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/stack_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/simplify_ink_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/warp_ink_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/edge_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/distort_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/warp_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/redraw_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/outline_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/symmetry_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/markers_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/blob_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/stroke_style_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/parallel_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/offset_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/corners_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/simplify_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/color_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/replica_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/erase_scan_check.mojo
mojo run -D ASSERT=all -I src tests/host_copy_slice.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/same_paint_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/tilt_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/favorites_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/ruler_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/response_check.mojo
mojo run -D ASSERT=all -I src tests/vector_editor/snap_check.mojo
mojo run -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/trace_copy_check.mojo
mojo build -D ASSERT=all -I src tests/vector_editor/smooth_check.mojo -o "$build/smooth"
if [[ "${MOXI_VECTOR_INKSCAPE:-0}" == 1 ]]; then
  validator="$PWD/examples/vector_editor/smooth_validate.py"
  (cd "$build" && ./smooth --export && python3 "$validator")
else
  "$build/smooth"
fi
mojo build -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/transform_check.mojo -o "$build/turn"
if [[ "${MOXI_VECTOR_INKSCAPE:-0}" == 1 ]]; then
  validator="$PWD/examples/vector_editor/transform_validate.py"
  (cd "$build" && ./turn --export && python3 "$validator")
else
  "$build/turn"
fi
mojo build -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/radial_check.mojo -o "$build/radial"
if [[ "${MOXI_VECTOR_INKSCAPE:-0}" == 1 ]]; then
  validator="$PWD/examples/vector_editor/radial_validate.py"
  (cd "$build" && ./radial --export && python3 "$validator")
else
  "$build/radial"
fi
for check in visibility lasso; do
  mojo build -D ASSERT=all -I src -I examples/vector_editor "tests/vector_editor/${check}_check.mojo" -o "$build/$check"
  "$build/$check" --contracts
done
for check in fill bezier shapes; do
  mojo run -D ASSERT=all -I src "tests/vector_editor/${check}_check.mojo"
done
for check in ink reduce curve_storage archive pick curve; do
  mojo run -D ASSERT=all -I src "examples/vector_editor/${check}_check.mojo"
done
mojo build -D ASSERT=all -I src examples/vector_editor/svg_ink_check.mojo -o "$build/svg_ink"
"$build/svg_ink" --bench
mojo run -D ASSERT=all -I src examples/vector_editor/layer_slots_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/mark_storage_check.mojo
mojo run -D ASSERT=all -I src examples/vector_editor/studio_check.mojo > "$build/studio.svg"
python3 - "$build/studio.svg" <<'PY'
import sys, xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
paths = root.findall('{http://www.w3.org/2000/svg}path')
assert len(paths) == 3
assert paths[0].get('stroke-linecap') == 'round'
assert '999.0 999.0' not in paths[1].get('d')
assert paths[2].get('d').startswith('M41.0 44.0')
print('Studio history and SVG structure passed')
PY
mojo build -I src -I examples/mobile/vector-editor -I examples/mobile --emit object \
  native/hosts/portable_app.mojo -o "$build/app.o"
cc "${flags[@]}" -DMOXI_TEST_VECTOR_EDITOR=1 tests/mobile_app_abi.c \
  tests/host_file_export_host.c native/hosts/mojo_apple_runtime.c tests/mobile_ios_stubs.c \
  "$build/app.o" -lm -o "$build/abi"
"$build/abi"
