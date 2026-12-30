#!/usr/bin/env bash
# Native ARM64 debug build of a hosted Mojo application.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/hosted_app.sh
hosted_app "${1:-}"
sdk=${ANDROID_HOME:-"$HOME/Library/Android/sdk"}
tools="$sdk/build-tools/36.0.0"
jar="$sdk/platforms/android-36/android.jar"
host=native/android/hosted
ndk=${ANDROID_NDK_HOME:-"$sdk/ndk/28.2.13676358"}
case "$(uname -s)" in
  Darwin) platform=darwin-x86_64 ;;
  Linux) platform=linux-x86_64 ;;
  *) echo "Use a macOS or Linux NDK" >&2; exit 1 ;;
esac
bin="$ndk/toolchains/llvm/prebuilt/$platform/bin"
cc="$bin/aarch64-linux-android30-clang"
[[ -x $cc ]] || { echo "Install Android NDK 28.2.13676358 or set ANDROID_NDK_HOME" >&2; exit 1; }
out="$PWD/$output/android"
if [[ -z ${JAVA_HOME:-} && -d /opt/homebrew/opt/openjdk@17 ]]; then
  export JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home
fi
export PATH="${JAVA_HOME:?Set JAVA_HOME to JDK 17}/bin:$tools:$PATH"
mkdir -p "$out"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/classes" "$tmp/lib/arm64-v8a"
mojo build -j 2 native/hosts/portable_app.mojo "${flags[@]}" \
  --target-triple aarch64-unknown-linux-android30 --target-cpu generic --emit object -o "$tmp/app.o"
"$cc" -O2 -Wall -Wextra -Werror -std=c11 -fPIC -shared -Wl,-z,defs,-z,max-page-size=16384 \
  -Inative/hosts "$host"/*.c native/hosts/moxi_ink_{journal,quota}.c "$tmp/app.o" \
  -lm -o "$tmp/lib/arm64-v8a/libmoxi_host.so"
"$bin/llvm-strip" --strip-unneeded "$tmp/lib/arm64-v8a/libmoxi_host.so"
javac --release 11 -classpath "$jar" -d "$tmp/classes" "$host"/*.java
d8 --lib "$jar" --min-api 30 --output "$tmp" "$tmp"/classes/org/moxi/host/*.class
sed -e "s/@PACKAGE@/$package/g" -e "s|@TITLE@|$title|g" "$host/AndroidManifest.xml" > "$tmp/AndroidManifest.xml"
aapt2 link -I "$jar" --manifest "$tmp/AndroidManifest.xml" --min-sdk-version 30 \
  --target-sdk-version 36 -o "$tmp/app.apk"
(cd "$tmp"; zip -q -0 app.apk classes.dex lib/arm64-v8a/libmoxi_host.so)
if [[ $id == vector-editor ]]; then
  mkdir -p "$tmp/assets"
  cp assets/math/OFL.txt "$tmp/assets/Lettering-OFL.txt"
  (cd "$tmp"; zip -q app.apk assets/Lettering-OFL.txt)
fi
zipalign -P 16 4 "$tmp/app.apk" "$tmp/aligned.apk"
if [[ ! -f "$out/debug.jks" ]]; then
  keytool -genkeypair -keystore "$out/debug.jks" -storepass android -keypass android \
    -alias androiddebugkey -keyalg RSA -validity 3650 -dname 'CN=Android Debug'
fi
apksigner sign --ks "$out/debug.jks" --ks-pass pass:android --out "$out/$artifact.apk" "$tmp/aligned.apk"
apksigner verify "$out/$artifact.apk"
