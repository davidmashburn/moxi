# Shared hosted build metadata. Accept registry IDs and the original source paths.
source scripts/ios_app_registry.sh
hosted_app() {
  local arg=${1:-vector-editor}
  id=${arg%/}
  id=${id#./}
  id=${id#examples/mobile/}
  ios_app_resolve_metadata "$id" || return
  app="examples/mobile/$id"
  title=$MOXI_IOS_DISPLAY_NAME
  package="org.moxi.demo.${id//-/_}"
  output="output/hosted/$id"
  artifact=MoxiHost
  if [[ $id == vector-editor ]]; then
    output=output/vector
    package=org.moxi.ink
    artifact=MoxiInk
  fi
  flags=(-D MOXI_PORTABLE_HOST=1 -D MOXI_CANVAS_HOST=1 -I src -I "$app" -I examples/mobile)
}
