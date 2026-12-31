#!/usr/bin/env bash
# Build an isolated arm64 APK. Never install it or reuse the host's package ID.
set -euo pipefail
cd "$(dirname "$0")/../../.."
probe=experiments/mobile-runtime
sdk=${ANDROID_SDK_ROOT:-${ANDROID_HOME:-"$HOME/Library/Android/sdk"}}
jar="$sdk/platforms/android-36/android.jar"
tools=${ANDROID_BUILD_TOOLS:-"$sdk/build-tools/36.0.0"}
dump=${LLVM_OBJDUMP:-$(command -v llvm-objdump || command -v objdump)}
[[ -f "$jar" ]] || { echo "Missing Android platform: $jar" >&2; exit 1; }
for tool in aapt aapt2 d8 zipalign apksigner; do
    [[ -x "$tools/$tool" ]] || { echo "Missing build tool: $tools/$tool" >&2; exit 1; }
done

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/classes" "$work/package/lib/arm64-v8a" dist/mobile-runtime
target=aarch64-linux-android26
mode=${1:-probe}
case "$mode" in
  probe)
    activity=org.moxi.probe.CounterActivity
    java_source="$probe/android/CounterActivity.java"
    manifest="$probe/android/AndroidManifest.xml"
    library="$work/package/lib/arm64-v8a/libcounter.so"
    exports=(Java_org_moxi_probe_CounterActivity_increment moxi_mobile_increment)
    mojo build -I src --target-triple "$target" --emit object "$probe/counter.mojo" -o "$work/counter.o"
    bash "$probe/check-object.sh" android "$work/counter.o"
    mojo build --target-triple "$target" --emit object "$probe/android/bridge.mojo" -o "$work/bridge.o"
    # This scalar model needs no runtime. Fail the link if that changes.
    "${LLD:-lld}" -flavor gnu -shared -z defs -z max-page-size=16384 -soname libcounter.so \
        "$work/bridge.o" "$work/counter.o" -o "$library"
    ;;
  shell|fallback)
    activity=org.moxi.host.MoxiActivity
    java_source=native/tests/android-shell/MoxiActivity.java
    manifest=native/tests/android-shell/AndroidManifest.xml
    library="$work/package/lib/arm64-v8a/libmoxi_host.so"
    exports=(Java_org_moxi_host_MoxiActivity_nativeAction
             Java_org_moxi_host_MoxiActivity_nativeCounterText moxi_android_host_action)
    ndk=${ANDROID_NDK_HOME:?set ANDROID_NDK_HOME to the NDK root}
    counter_object=
    if [[ "$mode" == shell ]]; then
        mojo build -I src -I examples/mobile -I examples/mobile/counter \
            --target-triple "$target" --emit object "$probe/android/action.mojo" -o "$work/action.o"
        counter_object="$work/action.o"
        exports+=(moxi_mobile_action)
    fi
    "${CMAKE:-cmake}" -S native/tests/android-shell -B "$work/cmake" \
        -DCMAKE_TOOLCHAIN_FILE="$ndk/build/cmake/android.toolchain.cmake" \
        -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-26 -DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON \
        -DCMAKE_BUILD_TYPE=Release "-DMOXI_ANDROID_COUNTER_OBJECT=$counter_object"
    "${CMAKE:-cmake}" --build "$work/cmake"
    cp "$work/cmake/libmoxi_host.so" "$library"
    ;;
  *) echo "usage: $0 [probe|shell|fallback]" >&2; exit 2 ;;
esac
symbols=$("$dump" -T "$library")
if [[ "$mode" == fallback && "$symbols" == *moxi_mobile_action* ]]; then
    echo "Unexpected Mojo action in fallback library" >&2
    exit 1
fi
for symbol in "${exports[@]}"; do
    grep -E "[[:space:]]DF[[:space:]]+\.text[[:space:]]+[[:xdigit:]]+[[:space:]]+$symbol$" <<<"$symbols"
done

javac -source 8 -target 8 -Xlint:-options -classpath "$jar" -d "$work/classes" \
    "$java_source"
"$tools/d8" --lib "$jar" --min-api 26 --output "$work/package" \
    "$work/classes"/org/moxi/*/*.class
nonce=$(uuidgen | tr -d '-' | tr 'A-Z' 'a-z')
id="org.moxi.probe.run$nonce"
"$tools/aapt2" link -I "$jar" --manifest "$manifest" \
    --rename-manifest-package "$id" --min-sdk-version 26 --target-sdk-version 36 \
    --version-code 1 --version-name 1 -o "$work/base.apk"
(cd "$work/package" && zip -q "$work/base.apk" classes.dex "lib/arm64-v8a/${library##*/}")
"$tools/zipalign" -P 16 4 "$work/base.apk" "$work/aligned.apk"

keytool -genkeypair -keystore "$work/debug.jks" -storepass android -keypass android \
    -alias probe -dname "CN=Moxi Counter Probe" -keyalg RSA -keysize 2048 -validity 7
apk="dist/mobile-runtime/$id.apk"
"$tools/apksigner" sign --ks "$work/debug.jks" --ks-pass pass:android \
    --v4-signing-enabled false --out "$work/signed.apk" "$work/aligned.apk"
"$tools/apksigner" verify "$work/signed.apk"
"$tools/zipalign" -c -P 16 4 "$work/signed.apk"
badging=$("$tools/aapt" dump badging "$work/signed.apk")
for field in "package: name='$id'" "sdkVersion:'26'" "targetSdkVersion:'36'" \
    "native-code: 'arm64-v8a'" "launchable-activity: name='$activity'"; do
    grep -F "$field" <<<"$badging"
done
mv "$work/signed.apk" "$apk"
echo "APK: $apk"
echo "Activity: $id/$activity"
