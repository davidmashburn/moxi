"""Catalog Hello Component via the shared component host."""

from moxi.hosted_component import HostedComponent
from moxi_demo.hello import HelloComponent

comptime App = HostedComponent[HelloComponent]