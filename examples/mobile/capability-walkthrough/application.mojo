"""Catalog Capability Bus Walkthrough via the shared component host."""

from moxi.hosted_component import HostedComponent
from moxi_demo.capability_walkthrough import CapabilityWalkthroughState

comptime App = HostedComponent[CapabilityWalkthroughState]