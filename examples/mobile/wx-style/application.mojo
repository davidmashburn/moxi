"""Catalog wxPython-style showcase via the shared component host."""

from moxi.hosted_component import HostedSceneComponent
from moxi_demo.wxstyle import WxStyleState

comptime App = HostedSceneComponent[WxStyleState]