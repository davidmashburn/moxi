"""The existing Theme Showcase component, shared by iOS and Mac Catalyst."""

from moxi.hosted_component import HostedComponent
from moxi_demo.theme_showcase import ThemeShowcaseState

comptime App = HostedComponent[ThemeShowcaseState]
