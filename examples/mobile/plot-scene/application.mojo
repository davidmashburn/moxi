"""Catalog Plot Scene via the scene-aware hosted component."""

from moxi.hosted_component import HostedSceneComponent
from moxi_demo.plot_catalog import PlotSceneDemo

comptime App = HostedSceneComponent[PlotSceneDemo]