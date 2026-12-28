#!/usr/bin/env bash
set -euo pipefail
unset SDKROOT DERIVED_FILE_DIR ARCHS IPHONEOS_DEPLOYMENT_TARGET
cd "$(dirname "$0")/.."
python3 scripts/check_app_boundary.py
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
mojo run -I src -I examples/mobile tests/mobile_app_models.mojo
mojo run -I src tests/hosted_scroll_extent.mojo
mojo run -I src tests/ripple_canvas.mojo
# shellcheck source=ios_app_registry.sh
source "$(dirname "$0")/ios_app_registry.sh"
# shellcheck disable=SC2046
for app in $(ios_app_all_ids); do
  test_kind=$(tr '[:lower:]-' '[:upper:]_' <<< "$app")
  ios_app_resolve_metadata "$app"
  mojo build -I src -I "examples/mobile/$app" -I examples/mobile --emit object native/hosts/portable_app.mojo -o "$build/$app.o"
  defines=("-DMOXI_TEST_$test_kind=1")
  case "$app" in
    spring|counter|ripple|theme|form|vector-editor) ;;
    editors|shared) defines+=("-DMOXI_TEST_HOSTED_AUTHORING=1") ;;
    workspace) defines+=("-DMOXI_TEST_HOSTED_INPUT=1" "-DMOXI_TEST_WORKSPACE_INPUT=1") ;;
    interaction) defines+=("-DMOXI_TEST_HOSTED_INPUT=1" "-DMOXI_TEST_INTERACTION=1") ;;
    wx-style) defines+=("-DMOXI_TEST_HOSTED_CATALOG=1" "-DMOXI_TEST_HOSTED_SCENE=1" "-DMOXI_TEST_HOSTED_INPUT=1" "-DMOXI_TEST_WX_STYLE=1") ;;
    composed) defines+=("-DMOXI_TEST_HOSTED_CATALOG=1" "-DMOXI_TEST_COMPOSED=1") ;;
    animation) defines+=("-DMOXI_TEST_HOSTED_CATALOG=1" "-DMOXI_TEST_ANIMATION=1") ;;
    plot-scene|plot-gallery|plot-svg|metal-scene|editable-showcase|formula-editor) defines+=("-DMOXI_TEST_HOSTED_CATALOG=1" "-DMOXI_TEST_HOSTED_SCENE=1") ;;
    fractal) defines+=("-DMOXI_TEST_HOSTED_CATALOG=1" "-DMOXI_TEST_HOSTED_SCENE=1" "-DMOXI_TEST_FRACTAL=1") ;;
    *) defines+=("-DMOXI_TEST_HOSTED_CATALOG=1") ;;
  esac
  cc -std=c11 -Wall -Wextra -Werror "${defines[@]}" -c tests/mobile_app_abi.c -o "$build/abi.o"
  cc -std=c11 -Wall -Wextra -Werror -c tests/host_file_export_host.c -o "$build/file_export.o"
  cc -std=c11 -Wall -Wextra -Werror -c native/hosts/mojo_apple_runtime.c -o "$build/runtime.o"
  cc -std=c11 -Wall -Wextra -Werror -c tests/mobile_ios_stubs.c -o "$build/ios_stubs.o"
  link=("$build/abi.o" "$build/file_export.o" "$build/runtime.o" "$build/ios_stubs.o" "$build/$app.o" -lm)
  linker=cc
  case "$app" in
    coretext)
      clang -O2 -Wall -Wextra -Werror -fobjc-arc -fmodules -c native/macos_text.m -o "$build/coretext_native.o"
      link+=("$build/coretext_native.o" -framework CoreText -framework Cocoa)
      ;;
    formula-editor)
      cc -std=c11 -Wall -Wextra -Werror -c tests/mobile_math_stubs.c -o "$build/math_stubs.o"
      link+=("$build/math_stubs.o")
      ;;
    metal-scene)
      clang -O2 -Wall -Wextra -Werror -fobjc-arc -fmodules -c native/macos_metal.m -o "$build/metal_native.o"
      link+=("$build/metal_native.o" -framework Metal -framework QuartzCore -framework CoreText -framework CoreGraphics -framework Foundation)
      ;;
    harfbuzz)
      if pkg-config --exists harfbuzz freetype2 fontconfig; then
        read -r -a hb_cflags <<< "$(pkg-config --cflags harfbuzz freetype2 fontconfig)"
        read -r -a hb_libs <<< "$(pkg-config --libs harfbuzz freetype2 fontconfig)"
        clang++ -std=c++17 -O2 -Wall -Wextra -Werror "${hb_cflags[@]}" -c native/harfbuzz_collection.cpp -o "$build/harfbuzz_collection.o"
        linker=clang++
        link+=("$build/harfbuzz_collection.o" "${hb_libs[@]}")
      fi
      ;;
  esac
  if [[ "$linker" == clang++ ]]; then
    clang++ -Wall -Wextra -Werror "${link[@]}" -o "$build/$app"
  else
    cc -std=c11 -Wall -Wextra -Werror "${link[@]}" -o "$build/$app"
  fi
  "$build/$app"
done
if pkg-config --exists harfbuzz freetype2 fontconfig; then
  read -r -a hb_libs <<< "$(pkg-config --libs harfbuzz freetype2 fontconfig)"
  clang -O2 -Wall -Wextra -Werror -fobjc-arc -fmodules -c native/macos_text.m -o "$build/lesson_coretext.o"
  lesson_link=(-Xlinker "$build/lesson_coretext.o" -Xlinker -framework -Xlinker CoreText
    -Xlinker -framework -Xlinker Cocoa -Xlinker "$build/harfbuzz_collection.o" -Xlinker -lc++)
  for flag in "${hb_libs[@]}"; do lesson_link+=(-Xlinker "$flag"); done
  mojo build -I src "${lesson_link[@]}" tests/text_shaping_lesson.mojo -o "$build/text_shaping_lesson"
  "$build/text_shaping_lesson"
else
  echo "text_shaping_lesson skipped: HarfBuzz pkg-config dependencies unavailable" >&2
fi
cc -std=c11 -Wall -Wextra -Werror -c tests/hosted_component_frame_host.c -o "$build/hosted_frame_host.o"
cc -std=c11 -Wall -Wextra -Werror -c tests/host_file_export_host.c -o "$build/hosted_file_export.o"
mojo build -I src tests/hosted_component_frame.mojo \
  -Xlinker "$build/hosted_frame_host.o" -Xlinker "$build/hosted_file_export.o" -Xlinker -lm -o "$build/hosted_frame"
"$build/hosted_frame"
if pkg-config --exists harfbuzz; then
  # Build against this checkout, independent of previous math demo builds.
  if [[ -n "${MOXI_HARFBUZZ_PREFIX:-}" ]]; then
    math_cflags=("-I$MOXI_HARFBUZZ_PREFIX/include/harfbuzz")
    math_libs=("$MOXI_HARFBUZZ_PREFIX/lib/libharfbuzz.dylib")
  else
    read -r -a math_cflags <<< "$(pkg-config --cflags harfbuzz)"
    read -r -a math_libs <<< "$(pkg-config --libs harfbuzz)"
  fi
  clang -O2 -Wall -Wextra -Werror -fobjc-arc -fmodules -c native/macos_window.m -o "$build/window.o"
  clang -O2 -Wall -Wextra -Werror -fobjc-arc -fmodules "${math_cflags[@]}" -c native/math/font.m -o "$build/font.o"
  cc -std=c11 -Wall -Wextra -Werror -c tests/hosted_component_math_frame_host.c \
    -o "$build/math_frame_host.o"
  cc -std=c11 -Wall -Wextra -Werror -c tests/mobile_ios_stubs.c -o "$build/math_frame_ios_stubs.o"
  math_link=(-Xlinker "$build/window.o" -Xlinker "$build/font.o" -Xlinker "$build/math_frame_host.o"
    -Xlinker "$build/math_frame_ios_stubs.o" -Xlinker -framework -Xlinker Cocoa
    -Xlinker -framework -Xlinker CoreText)
  for flag in "${math_libs[@]}"; do math_link+=(-Xlinker "$flag"); done
  mojo build -I src tests/hosted_component_math_frame.mojo "${math_link[@]}" -o "$build/math_frame"
  "$build/math_frame"
else
  echo "hosted_component_math_frame skipped: HarfBuzz unavailable" >&2
fi
cc -std=c11 -Wall -Wextra -Werror -c tests/hosted_component_frame_host.c -o "$build/hosted_input_host.o"
mojo build -I src tests/hosted_component_input.mojo \
  -Xlinker "$build/hosted_input_host.o" -Xlinker "$build/hosted_file_export.o" -Xlinker -lm -o "$build/hosted_input"
"$build/hosted_input"
mojo build -I src tests/plot_gallery_hosted.mojo \
  -Xlinker "$build/hosted_file_export.o" -Xlinker -lm -o "$build/plot_gallery_hosted"
"$build/plot_gallery_hosted"
mojo build -I src tests/plot_svg_export_hosted.mojo \
  -Xlinker "$build/hosted_file_export.o" -Xlinker -lm -o "$build/plot_svg_export_hosted"
"$build/plot_svg_export_hosted"
mojo build -I src -I tests/hosted_app_lifetime --emit object native/hosts/portable_app.mojo -o "$build/lifetime.o"
cc -std=c11 -Wall -Wextra -Werror tests/hosted_app_lifetime.c \
  "$build/lifetime.o" -o "$build/lifetime"
"$build/lifetime"
