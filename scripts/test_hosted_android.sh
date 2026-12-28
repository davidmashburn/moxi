#!/usr/bin/env bash
# Test the signed build's DEX and native library in a disposable instrumentation app.
set -euo pipefail
cd "$(dirname "$0")/.."
sdk=${ANDROID_HOME:-"$HOME/Library/Android/sdk"}
jar="$sdk/platforms/android-36/android.jar"
if [[ -z ${JAVA_HOME:-} && -d /opt/homebrew/opt/openjdk@17 ]]; then
  export JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home
fi
export PATH="${JAVA_HOME:?Set JAVA_HOME to JDK 17}/bin:$sdk/build-tools/36.0.0:$sdk/platform-tools:$PATH"
out="$PWD/output/vector/android"
apk="$out/MoxiInk.apk"
apksigner verify "$apk"
zipalign -c -P 16 4 "$apk"
python3 - "$apk" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as apk:
    so = apk.read('lib/arm64-v8a/libmoxi_host.so')
    assert so.startswith(b'\x7fELF\x02\x01') and int.from_bytes(so[18:20], 'little') == 183
    for symbol in (b'moxi_app_frame', b'moxi_app_ink_input', b'Java_org_moxi_host_HostView_frame'):
        assert symbol in so, symbol
    assert all(not name.endswith(('.wasm','.html','.js')) for name in apk.namelist())
    assert all(b'Landroid/webkit/' not in apk.read(n) for n in apk.namelist() if n.endswith('.dex'))
print('Verified signed ARM64 native host, Mojo entry points and no Android WebKit or web payload')
PY
if [[ ${1:-} == --package-only ]]; then exit 0; fi
tmp=$(mktemp -d)
package=org.moxi.host.verification
installed=0
cleanup() {
  if [[ $installed == 1 ]]; then adb uninstall "$package"; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
mkdir "$tmp/classes" "$tmp/assets" "$tmp/test"
cp examples/vector_editor/fixtures/moth.svg "$tmp/assets/"
unzip -q "$apk" classes.dex 'lib/*' -d "$tmp"
sed -e "s/package=\"org.moxi.ink\"/package=\"$package\"/" \
    -e "/<application/i\\
    <instrumentation android:name=\"org.moxi.host.AndroidPen\" android:targetPackage=\"$package\"/>
" native/android/hosted/AndroidManifest.xml > "$tmp/AndroidManifest.xml"
javac --release 11 -classpath "$jar" -d "$tmp/classes" native/android/hosted/*.java tests/AndroidPen.java
d8 --lib "$jar" --min-api 30 --output "$tmp/test" "$tmp/classes/org/moxi/host/AndroidPen.class"
mv "$tmp/test/classes.dex" "$tmp/classes2.dex"
aapt2 link -I "$jar" --manifest "$tmp/AndroidManifest.xml" --min-sdk-version 30 \
  --target-sdk-version 36 -A "$tmp/assets" -o "$tmp/test.apk"
(cd "$tmp"; zip -q -0 test.apk classes*.dex lib/arm64-v8a/libmoxi_host.so)
zipalign -P 16 4 "$tmp/test.apk" "$tmp/aligned.apk"
apksigner sign --ks "$out/debug.jks" --ks-pass pass:android --out "$tmp/signed.apk" "$tmp/aligned.apk"
# Never replace or uninstall a pre-existing app.
adb install --no-incremental -R "$tmp/signed.apk"
installed=1
adb shell am instrument -w "$package/org.moxi.host.AndroidPen" | tee "$tmp/result"
grep -q 'result=PASS Android native' "$tmp/result"
