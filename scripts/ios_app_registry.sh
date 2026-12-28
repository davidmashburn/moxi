#!/usr/bin/env bash
# Single source of portable iOS app ids, bundle metadata, and output subdirs.
ios_app_resolve_metadata() {
  local app=${1:?}
  MOXI_IOS_DOCUMENT_SERVICES=0
  MOXI_IOS_ROTATABLE_TABLET=0
  case "$app" in
    vector-editor)    MOXI_IOS_DISPLAY_NAME='Moxi Ink';            MOXI_IOS_BUNDLE_ID=org.moxi.vector-editor; MOXI_IOS_SUBDIR=/vector-editor
                      MOXI_IOS_DOCUMENT_SERVICES=1; MOXI_IOS_ROTATABLE_TABLET=1 ;;
    spring)           MOXI_IOS_DISPLAY_NAME='Spring Study';        MOXI_IOS_BUNDLE_ID=org.moxi.host-demo;      MOXI_IOS_SUBDIR="" ;;
    counter)          MOXI_IOS_DISPLAY_NAME=Counter;               MOXI_IOS_BUNDLE_ID=org.moxi.counter;       MOXI_IOS_SUBDIR=/counter ;;
    ripple)           MOXI_IOS_DISPLAY_NAME='Ripple Tank';         MOXI_IOS_BUNDLE_ID=org.moxi.ripple;        MOXI_IOS_SUBDIR=/ripple ;;
    theme)            MOXI_IOS_DISPLAY_NAME='Theme Showcase';       MOXI_IOS_BUNDLE_ID=org.moxi.theme;         MOXI_IOS_SUBDIR=/theme ;;
    form)             MOXI_IOS_DISPLAY_NAME='Moxi Form';           MOXI_IOS_BUNDLE_ID=org.moxi.form;          MOXI_IOS_SUBDIR=/form ;;
    hello-window)     MOXI_IOS_DISPLAY_NAME='Hello Window';        MOXI_IOS_BUNDLE_ID=org.moxi.hello-window;  MOXI_IOS_SUBDIR=/hello-window ;;
    hello-component)  MOXI_IOS_DISPLAY_NAME='Hello Component';     MOXI_IOS_BUNDLE_ID=org.moxi.hello-component; MOXI_IOS_SUBDIR=/hello-component ;;
    alignment)        MOXI_IOS_DISPLAY_NAME=Alignment;             MOXI_IOS_BUNDLE_ID=org.moxi.alignment;     MOXI_IOS_SUBDIR=/alignment ;;
    row)              MOXI_IOS_DISPLAY_NAME='Row Layout';          MOXI_IOS_BUNDLE_ID=org.moxi.row;           MOXI_IOS_SUBDIR=/row ;;
    wrapped)          MOXI_IOS_DISPLAY_NAME='Wrapped Text';        MOXI_IOS_BUNDLE_ID=org.moxi.wrapped;       MOXI_IOS_SUBDIR=/wrapped ;;
    nested)           MOXI_IOS_DISPLAY_NAME='Nested Containers';   MOXI_IOS_BUNDLE_ID=org.moxi.nested;        MOXI_IOS_SUBDIR=/nested ;;
    editors)          MOXI_IOS_DISPLAY_NAME=Editors;             MOXI_IOS_BUNDLE_ID=org.moxi.editors;       MOXI_IOS_SUBDIR=/editors ;;
    shared)           MOXI_IOS_DISPLAY_NAME='Shared document';   MOXI_IOS_BUNDLE_ID=org.moxi.shared;        MOXI_IOS_SUBDIR=/shared ;;
    workspace)        MOXI_IOS_DISPLAY_NAME=Workspace;           MOXI_IOS_BUNDLE_ID=org.moxi.workspace;    MOXI_IOS_SUBDIR=/workspace ;;
    composed)         MOXI_IOS_DISPLAY_NAME='Composed Components'; MOXI_IOS_BUNDLE_ID=org.moxi.composed;    MOXI_IOS_SUBDIR=/composed ;;
    wx-style)         MOXI_IOS_DISPLAY_NAME='wxPython-style Showcase'; MOXI_IOS_BUNDLE_ID=org.moxi.wx-style; MOXI_IOS_SUBDIR=/wx-style ;;
    interaction)      MOXI_IOS_DISPLAY_NAME='Interaction Lab'; MOXI_IOS_BUNDLE_ID=org.moxi.interaction; MOXI_IOS_SUBDIR=/interaction ;;
    capability-walkthrough) MOXI_IOS_DISPLAY_NAME='Capability Walkthrough'; MOXI_IOS_BUNDLE_ID=org.moxi.capability-walkthrough; MOXI_IOS_SUBDIR=/capability-walkthrough ;;
    not-implemented)  MOXI_IOS_DISPLAY_NAME='Not implemented pattern'; MOXI_IOS_BUNDLE_ID=org.moxi.not-implemented; MOXI_IOS_SUBDIR=/not-implemented ;;
    animation)        MOXI_IOS_DISPLAY_NAME='Animation'; MOXI_IOS_BUNDLE_ID=org.moxi.animation; MOXI_IOS_SUBDIR=/animation ;;
    coretext)         MOXI_IOS_DISPLAY_NAME='CoreText Shaping'; MOXI_IOS_BUNDLE_ID=org.moxi.coretext; MOXI_IOS_SUBDIR=/coretext ;;
    harfbuzz)         MOXI_IOS_DISPLAY_NAME='HarfBuzz Shaping'; MOXI_IOS_BUNDLE_ID=org.moxi.harfbuzz; MOXI_IOS_SUBDIR=/harfbuzz ;;
    plot-scene)       MOXI_IOS_DISPLAY_NAME='Plot Scene'; MOXI_IOS_BUNDLE_ID=org.moxi.plot-scene; MOXI_IOS_SUBDIR=/plot-scene ;;
    plot-gallery)     MOXI_IOS_DISPLAY_NAME='Plot Gallery'; MOXI_IOS_BUNDLE_ID=org.moxi.plot-gallery; MOXI_IOS_SUBDIR=/plot-gallery ;;
    plot-svg)         MOXI_IOS_DISPLAY_NAME='Plot SVG Export'; MOXI_IOS_BUNDLE_ID=org.moxi.plot-svg; MOXI_IOS_SUBDIR=/plot-svg ;;
    fractal)          MOXI_IOS_DISPLAY_NAME='Line Fractal'; MOXI_IOS_BUNDLE_ID=org.moxi.fractal; MOXI_IOS_SUBDIR=/fractal ;;
    metal-scene)      MOXI_IOS_DISPLAY_NAME='Metal Scene'; MOXI_IOS_BUNDLE_ID=org.moxi.metal-scene; MOXI_IOS_SUBDIR=/metal-scene ;;
    authoring-counter) MOXI_IOS_DISPLAY_NAME='Counter (Catalog)'; MOXI_IOS_BUNDLE_ID=org.moxi.authoring-counter; MOXI_IOS_SUBDIR=/authoring-counter ;;
    editable-showcase) MOXI_IOS_DISPLAY_NAME='Editable Component'; MOXI_IOS_BUNDLE_ID=org.moxi.editable-showcase; MOXI_IOS_SUBDIR=/editable-showcase ;;
    formula-editor)   MOXI_IOS_DISPLAY_NAME='Formula Editor'; MOXI_IOS_BUNDLE_ID=org.moxi.formula-editor; MOXI_IOS_SUBDIR=/formula-editor ;;
    *)
      echo "Unknown Moxi app: $app" >&2
      return 2
      ;;
  esac
}

ios_app_usage_suffix() {
  echo 'spring|counter|ripple|theme|form|hello-window|hello-component|alignment|row|wrapped|nested|editors|shared|workspace|composed|wx-style|interaction|capability-walkthrough|not-implemented|animation|coretext|harfbuzz|plot-scene|plot-gallery|plot-svg|fractal|metal-scene|authoring-counter|editable-showcase|formula-editor|vector-editor'
}

# Portable app ids for shell iteration (stable order, space-separated).
ios_app_all_ids() {
  tr '|' ' ' <<<"$(ios_app_usage_suffix)"
}

# Map a desktop demo catalog pixi task to the portable iOS app directory id.
ios_app_id_for_catalog_task() {
  local task=${1:?}
  case "$task" in
    hello-window-demo) echo hello-window ;;
    component-demo) echo hello-component ;;
    authoring-editors) echo editors ;;
    counter-demo) echo authoring-counter ;;
    form-demo) echo form ;;
    authoring-shared) echo shared ;;
    authoring-workspace) echo workspace ;;
    nested-demo) echo nested ;;
    composed-demo) echo composed ;;
    wx-style-demo) echo wx-style ;;
    theme-showcase-demo) echo theme ;;
    interaction-showcase-demo) echo interaction ;;
    live-script-demo) echo editable-showcase ;;
    capability-bus-demo) echo capability-walkthrough ;;
    not-implemented-demo) echo not-implemented ;;
    row-demo) echo row ;;
    alignment-demo) echo alignment ;;
    wrapped-text-demo) echo wrapped ;;
    animation-demo) echo animation ;;
    plot-demo) echo plot-scene ;;
    plot-gallery) echo plot-gallery ;;
    plot-svg) echo plot-svg ;;
    interactive-fractal-demo) echo fractal ;;
    metal-demo) echo metal-scene ;;
    metal-window-demo) echo ripple ;;
    text-demo) echo coretext ;;
    harfbuzz-demo) echo harfbuzz ;;
    formula-editor-demo) echo formula-editor ;;
    *)
      echo "Unknown catalog task: $task" >&2
      return 2
      ;;
  esac
}

# Legacy portable demos without a desktop catalog row.
ios_app_legacy_only_ids() {
  echo 'spring counter vector-editor'
}