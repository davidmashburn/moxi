# Moxi mind map

The public consumer package lives at `src/moxi_mindmap` and requires `moxi` and
`moxi_canvas`. It needs no Freeplane runtime, Python runtime, network service,
plugin or scripting engine. The model, layout, codec and history run headlessly.
Optional storage links `src/moxi_mindmap/storage.cpp` with libxml2 and the
shared backend `native/posix_versioned_files.cpp` (C++17). Dialog and system-setting adapters are optional; the macOS
example links generic `native/macos_services.m` and `native/macos_system_services.m`.

Run `pixi run d04-mindmap-consumer` for a consumer compiled from three `.mojoc`
packages in a temporary directory without a source include path. Run
`pixi run d04-mindmap-app` for the native example. See the
[mind map guide](../../docs/mindmap.md) for scope, controls, limitations and
validation evidence.
