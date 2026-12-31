"""Catalog Nested Containers demo via the shared component host."""

from moxi.hosted_component import HostedComponent
from moxi_demo.nested import NestedState

comptime App = HostedComponent[NestedState]