"""Catalog Animation & Invalidation via the animating component host."""

from moxi.hosted_component import HostedAnimatingComponent
from moxi_demo.animation_demo import AnimationDemo

comptime App = HostedAnimatingComponent[AnimationDemo]