"""Catalog not-implemented pattern via the shared component host."""

from moxi.hosted_component import HostedComponent
from moxi_demo.not_implemented_demo import NotImplementedDemo

comptime App = HostedComponent[NotImplementedDemo]