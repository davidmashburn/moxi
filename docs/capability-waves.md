# Capability waves

A catalog mark can support row-based export before it has a specialized layout.
Use the table to tell which geometry, interaction, and comparison checks apply.

| Wave | Contents | Exit evidence |
| --- | --- | --- |
| A / overlap | point, line, bar, area, box, heatmap | complete: shared PlotSpec, scene replay, Canvas/SVG/software checks, Python exports |
| B / recipes | histogram, density, ECDF, regression, hexbin, error bars | Python value-boundary transforms and exports are implemented and benchmarked; Mojo PlotSpec already carries the matching transforms; native accessibility/interaction parity remains a promotion check |
| C / static catalog | all inventoried catalog marks | complete: canonical Python/Mojo PlotSpec names, static Scene/export geometry, row anchors, accessibility summaries, parity fixtures, and repeated catalog benchmarks |
| D0 / row-native geometry | grouped/stacked bars, waterfall/candlestick/span, polar/radial, graph/flow edges, calendar cells, sized points | complete locally: deterministic rectangle, sector, segment, and channel-aware Python geometry; matching interval/edge Scene primitives in Mojo; shared fixtures cover exports and anchors |
| D / specialized layouts | opt-in version 1 geometry for supported families | See [Wave A](plot-specialized-wave-a.md), [Wave B](plot-specialized-wave-b.md), and [Wave C](plot-specialized-wave-c.md) for input contracts, selection behavior, measured comparisons, and limits on reference parity |

The external `dataviz_mojo` catalog contains additional specialized marks. The
histogram row is promoted through the recipe lane; the other recipe marks are
Moxi-native capabilities rather than aliases for absent upstream marks. The
catalog names now share Moxi's value boundary through `PlotSpec` and
`PlotSpec.add_catalog_mark`. In the [inventory](dataviz-capabilities.tsv),
`compatible-static` describes the row-native contract and `compatible-layout-v1`
identifies rows recorded with specialized geometry. Consult the wave guides for
the exact version 1 coverage and comparison limits for each family.
