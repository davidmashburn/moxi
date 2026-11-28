# Moxi mind map

The public consumer package lives at `src/moxi_mindmap` and requires `moxi` and
`moxi_canvas`. It needs no Freeplane runtime, Python runtime, network service,
plugin or scripting engine. The model, layout, codec and history run headlessly.
The optional macOS storage adapter links `native/mindmap/storage.m` with Cocoa.

Run `pixi run d04-mindmap-consumer` for a consumer compiled from three `.mojoc`
packages in a temporary directory without a source include path. Run
`pixi run d04-mindmap-app` for the native example. See the
[mind map guide](../../docs/mindmap.md) for scope, controls, limitations and
validation evidence.
