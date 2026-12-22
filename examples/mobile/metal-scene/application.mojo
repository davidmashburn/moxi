"""Catalog Metal scene via the portable Metal scene host."""

from moxi.hosted_component import HostedMetalSceneComponent
from moxi_demo.metal_catalog import MetalSceneHostedDemo

comptime App = HostedMetalSceneComponent[MetalSceneHostedDemo]