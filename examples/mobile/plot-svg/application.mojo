"""Catalog Plot SVG export via the scene-aware hosted component."""

from moxi.hosted_component import HostedSceneComponent
from moxi_demo.plot_catalog import PlotSvgDemo

comptime App = HostedSceneComponent[PlotSvgDemo]