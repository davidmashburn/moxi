"""Catalog Composed Components via the shared component host."""

from moxi.composed import ComposedState
from moxi.hosted_component import HostedComponent

comptime App = HostedComponent[ComposedState]