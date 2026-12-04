# moxi_fractal API status

Generated from `src/moxi_fractal/__init__.mojo`, `docs/fractal-api-lanes.tsv`, and the compatibility snapshots. Run `pixi run api-status-check -- --write` after changing the public re-export list or a support lane. Unknown public modules fail the check. The support lane is a compatibility statement, not a claim that every host implements every backend feature.

- `stable-core`: compatibility-oriented value, component, layout, event, paint, and runtime contracts.
- `provisional`: useful support APIs that may still change before a 1.0 stability promise.
- `host-adapter`: platform, export, and native-host seams whose availability is backend-dependent.
- `demo/support`: examples, recipes, scenarios, and validation helpers; not package compatibility promises.
- `experimental`: optional integrations and capability/GPU/text slices still under active design.

| Export | Module | Support lane | Ownership |
| --- | --- | --- | --- |
| `FRACTAL_CANVAS_HEIGHT` | `moxi_fractal.fractal` | experimental | experimental or optional integration |
| `FRACTAL_CANVAS_ID` | `moxi_fractal.fractal` | experimental | experimental or optional integration |
| `FRACTAL_CANVAS_WIDTH` | `moxi_fractal.fractal` | experimental | experimental or optional integration |
| `FRACTAL_SCROLL_ID` | `moxi_fractal.fractal` | experimental | experimental or optional integration |
| `FRACTAL_DEPTH_UP_ID` | `moxi_fractal.fractal` | experimental | experimental or optional integration |
| `FRACTAL_GUIDES_ID` | `moxi_fractal.fractal` | experimental | experimental or optional integration |
| `FRACTAL_GROUP_CLASSIC` | `moxi_fractal.fractal` | experimental | experimental or optional integration |
| `FRACTAL_GROUP_EXPERIMENT` | `moxi_fractal.fractal` | experimental | experimental or optional integration |
| `FRACTAL_PRESET_BUTTON_BASE` | `moxi_fractal.fractal` | experimental | experimental or optional integration |
| `FRACTAL_PRESET_COUNT` | `moxi_fractal.fractal` | experimental | experimental or optional integration |
| `FractalCanvasPainter` | `moxi_fractal.fractal` | experimental | experimental or optional integration |
| `FractalGeometry` | `moxi_fractal.fractal` | experimental | experimental or optional integration |
| `FractalSegment` | `moxi_fractal.fractal` | experimental | experimental or optional integration |
| `FractalState` | `moxi_fractal.fractal` | experimental | experimental or optional integration |
| `fractal_preset_group` | `moxi_fractal.fractal` | experimental | experimental or optional integration |
| `fractal_preset_geometry` | `moxi_fractal.fractal` | experimental | experimental or optional integration |
| `fractal_preset_name` | `moxi_fractal.fractal` | experimental | experimental or optional integration |
| `FractalBenchmarkFixture` | `moxi_fractal.fixtures` | demo/support | examples, recipes, or validation support |
| `canonical_fractal_cases` | `moxi_fractal.fixtures` | demo/support | examples, recipes, or validation support |
| `canonical_fractal_depths` | `moxi_fractal.fixtures` | demo/support | examples, recipes, or validation support |
| `canonical_fractal_preset_ids` | `moxi_fractal.fixtures` | demo/support | examples, recipes, or validation support |
