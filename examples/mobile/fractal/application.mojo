"""Catalog interactive line fractal via the animating scene host."""

from moxi.hosted_component import HostedAnimatingSceneComponent
from moxi_demo.fractal_catalog import FractalHostedDemo

comptime App = HostedAnimatingSceneComponent[FractalHostedDemo]