"""Catalog Plot Gallery via the scene-aware hosted component."""

from moxi.hosted_component import HostedSceneComponent
from moxi_demo.plot_catalog import PlotGalleryDemo

comptime App = HostedSceneComponent[PlotGalleryDemo]