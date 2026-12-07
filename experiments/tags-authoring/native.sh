#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
node experiments/tags-authoring/compile.cjs
pixi run --locked native-object
app='experiments/tags-authoring/generated/Moxi Tags Experiment.app'
demo='experiments/tags-authoring/demo.mojo'
bundle_id='org.moxi.tags-experiment'
bundle_name='Moxi Tags Experiment'
if [[ "${1:-}" == '--drafts' ]]; then
  app='experiments/tags-authoring/generated/Moxi Keyed Drafts.app'
  demo='experiments/tags-authoring/keyed-demo.mojo'
  bundle_id='org.moxi.keyed-drafts'
  bundle_name='Moxi Keyed Drafts'
  shift
fi
mkdir -p "$app/Contents/MacOS"
pixi run --locked mojo build -I src -I experiments/tags-authoring -I experiments/tags-authoring/generated \
  -Xlinker native/macos_window.o -Xlinker -framework -Xlinker Cocoa \
  "$demo" -o "$app/Contents/MacOS/moxi-tags"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>moxi-tags</string>
<key>CFBundleIdentifier</key><string>$bundle_id</string>
<key>CFBundleName</key><string>$bundle_name</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
if [[ "${1:-}" != '--build-only' ]]; then open "$app"; fi
