"""Catalog Hello Window via the shared component host."""

from moxi.hosted_component import HostedComponent
from moxi_demo.hello import HelloWindow

comptime App = HostedComponent[HelloWindow]