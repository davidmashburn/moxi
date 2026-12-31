"""Catalog Wrapped Text demo via the shared component host."""

from moxi.hosted_component import HostedComponent
from moxi_demo.wrapped import WrappedTextState

comptime App = HostedComponent[WrappedTextState]