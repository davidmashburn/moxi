"""Interactive ten-step Moxi walkthrough built on CapabilityBus."""

from moxi import App, Rect, WindowConfig
from moxi_demo.capability_walkthrough import CapabilityWalkthroughState
from moxi.desktop import DesktopRenderer, DesktopWindow


def main() raises:
    var window = DesktopWindow()
    var renderer = DesktopRenderer()
    window.open(WindowConfig("Moxi · Capability Bus Walkthrough", 900.0, 680.0))
    var size = window.size()
    var app = App[CapabilityWalkthroughState](
        CapabilityWalkthroughState(),
        Rect(0.0, 0.0, size.width, size.height),
    )
    app.run(window, renderer)
