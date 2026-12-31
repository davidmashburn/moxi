#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mode=${1:-contract}
mkdir -p dist
build_storage() {
  local xml_flags=()
  if [[ $(uname -s) == Darwin ]]; then
    xml_flags=(-I "$(xcrun --show-sdk-path)/usr/include/libxml2")
  else
    read -r -a xml_flags <<< "$(pkg-config --cflags libxml-2.0)"
  fi
  clang++ -std=c++17 -Wall -Wextra -Werror "${xml_flags[@]}" "$@" src/moxi_mindmap/storage.cpp
}
case "$mode" in
  contract)
    for part in model layout application editor_switch fold_editor_history dense_hits failures reflow reflow_exact; do
      mojo run -I "$PWD/src" "tests/mindmap/$part.mojo" > "/tmp/moxi-d04-$part.log" 2>&1
      tail -n 1 "/tmp/moxi-d04-$part.log"
    done
    python3 tests/mindmap/reference_test.py > /tmp/moxi-d04-reference-inventory.log 2>&1
    cat /tmp/moxi-d04-reference-inventory.log ;;
  import)
    build_storage tests/mindmap/recording_files_test.cpp -lxml2 -o dist/moxi-recording-files-test
    ./dist/moxi-recording-files-test
    build_storage native/posix_versioned_files.cpp -shared -fPIC -lxml2 -o dist/moxi-mindmap-storage.dylib > /tmp/moxi-d04-storage-build.log 2>&1
    python3 tests/mindmap/storage_test.py "$PWD/dist/moxi-mindmap-storage.dylib" > /tmp/moxi-d04-storage-test.log 2>&1
    cat /tmp/moxi-d04-storage-test.log
    python3 -I tests/mindmap/recovery_bounds_test.py "$PWD/dist/moxi-mindmap-storage.dylib"
    python3 tests/mindmap/storage_crash_test.py
    clang++ -std=c++17 -Wall -Wextra -Werror -include tests/mindmap/directory_sync_fault.h -c native/posix_versioned_files.cpp -o dist/mindmap-session-files.o > /tmp/moxi-d04-save-session-build.log 2>&1
    build_storage -c -o dist/mindmap-session-storage.o >> /tmp/moxi-d04-save-session-build.log 2>&1
    clang -c -fobjc-arc -Wall -Wextra -Werror native/macos_system_services.m -o dist/mindmap-system.o >> /tmp/moxi-d04-save-session-build.log 2>&1
    mojo build -I src -Xlinker "$PWD/dist/mindmap-session-storage.o" -Xlinker "$PWD/dist/mindmap-session-files.o" -Xlinker "$PWD/dist/mindmap-system.o" -Xlinker -lc++ -Xlinker -lxml2 -Xlinker -framework -Xlinker Cocoa tests/mindmap/save_session.mojo -o dist/moxi-mindmap-save-session >> /tmp/moxi-d04-save-session-build.log 2>&1
    session_dir=$(mktemp -d /tmp/moxi-d04-save-session.XXXXXX)
    trap 'rm -rf "$session_dir"' EXIT
    clang++ -std=c++17 -Wall -Wextra -Werror tests/mindmap/versioned_files_test.cpp native/posix_versioned_files.cpp -o dist/moxi-versioned-files-test
    ./dist/moxi-versioned-files-test "$session_dir"
    ./dist/moxi-mindmap-save-session "$session_dir" > /tmp/moxi-d04-save-session.log 2>&1
    cat /tmp/moxi-d04-save-session.log
    MOXI_TEST_DIRECTORY_SYNC_FAILURE=1 ./dist/moxi-mindmap-save-session "$session_dir" --sync-failure
    cp tests/mindmap/fixtures/supported.mm "$session_dir/original.MM"
    for phase in --interrupt --open --recover; do
      ./dist/moxi-mindmap-save-session "$session_dir" "$phase"
      cmp tests/mindmap/fixtures/supported.mm "$session_dir/original.MM"
    done ;;
  build|build-replay|capture|app)
    if [[ "$mode" == capture ]]; then
      capture_snapshot=$(mktemp /tmp/moxi-d04-capture-sources.XXXXXX)
      trap 'rm -f "$capture_snapshot"' EXIT
      python3 scripts/mindmap/manifest.py --snapshot "$capture_snapshot"
    fi
    clang -c -fobjc-arc native/macos_text.m -o dist/mindmap-text.o > /tmp/moxi-d04-text-clang.log 2>&1
    window=native/macos_window.m
    replay=0
    binary=dist/moxi-mindmap
    if [[ "$mode" == capture || "$mode" == build-replay ]]; then
      window=native/tests/macos_window_replay.m
      replay=1
      binary=dist/moxi-mindmap-replay
    fi
    clang -c -fobjc-arc "$window" -o "dist/mindmap-window-$replay.o" > /tmp/moxi-d04-native-clang.log 2>&1
    clang++ -std=c++17 -Wall -Wextra -Werror -c native/posix_versioned_files.cpp -o dist/mindmap-files.o >> /tmp/moxi-d04-native-clang.log 2>&1
    build_storage -c -o dist/mindmap-storage.o >> /tmp/moxi-d04-native-clang.log 2>&1
    clang -c -fobjc-arc -Wall -Wextra -Werror native/macos_system_services.m -o dist/mindmap-system.o >> /tmp/moxi-d04-native-clang.log 2>&1
    clang -c -fobjc-arc -Wall -Wextra -Werror native/macos_services.m -o dist/mindmap-services.o >> /tmp/moxi-d04-native-clang.log 2>&1
    mojo build -D "MOXI_REPLAY=$replay" -I "$PWD/src" -Xlinker "$PWD/dist/mindmap-window-$replay.o" -Xlinker "$PWD/dist/mindmap-text.o" -Xlinker -framework -Xlinker CoreText -Xlinker "$PWD/dist/mindmap-storage.o" -Xlinker "$PWD/dist/mindmap-files.o" -Xlinker "$PWD/dist/mindmap-system.o" -Xlinker "$PWD/dist/mindmap-services.o" -Xlinker -lc++ -Xlinker -lxml2 -Xlinker -framework -Xlinker UniformTypeIdentifiers -Xlinker -framework -Xlinker Cocoa -Xlinker -framework -Xlinker QuartzCore examples/mindmap_native_app.mojo -o "$binary" > /tmp/moxi-d04-native-build.log 2>&1
    if [[ "$mode" == capture ]]; then
      python3 scripts/mindmap/manifest.py --capture "$capture_snapshot" > /tmp/moxi-d04-native-replay.log 2>&1
      tail -n 2 /tmp/moxi-d04-native-replay.log
    elif [[ "$mode" == app ]]; then
      ./dist/moxi-mindmap
    fi ;;
  consumer)
    clean=$(mktemp -d /tmp/moxi-d04-consumer.XXXXXX)
    mojo precompile -I src src/moxi -o "$clean/moxi.mojoc" > /tmp/moxi-d04-package-core.log 2>&1
    mojo precompile -I "$clean" src/moxi_canvas -o "$clean/moxi_canvas.mojoc" > /tmp/moxi-d04-package-canvas.log 2>&1
    mojo precompile -I "$clean" src/moxi_mindmap -o "$clean/moxi_mindmap.mojoc" > /tmp/moxi-d04-package-mindmap.log 2>&1
    cp tests/mindmap/consumer.mojo "$clean/main.mojo"
    (cd "$clean" && mojo run -I "$clean" main.mojo) > /tmp/moxi-d04-consumer.log 2>&1
    cat /tmp/moxi-d04-consumer.log ;;
  benchmark)
    mojo run -I src tests/mindmap/benchmark.mojo > /tmp/moxi-d04-benchmark.log 2>&1
    mojo run -I src tests/mindmap/app_benchmark.mojo > /tmp/moxi-d04-app-benchmark.log 2>&1
    cat /tmp/moxi-d04-benchmark.log /tmp/moxi-d04-app-benchmark.log ;;
  *) echo 'contract|import|build|build-replay|capture|app|consumer|benchmark'; exit 2 ;;
esac
