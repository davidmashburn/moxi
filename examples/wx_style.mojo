"""Interactive wxPython-style teaching demo for Moxi."""

from moxi import App, Rect, WindowConfig
from moxi_demo import WxStyleState
from moxi_demo.wxstyle import WX_APP_ICON_RESOURCE
from moxi.desktop import DesktopClipboard, DesktopRenderer, DesktopWindow, register_application_icon


def main() raises:
    var window = DesktopWindow()
    var renderer = DesktopRenderer()
    var clipboard = DesktopClipboard()
    window.open(WindowConfig("Moxi wxPython-style demo", 560.0, 1100.0))
    register_application_icon(renderer, WX_APP_ICON_RESOURCE, "Moxi application icon", 72, 72)
    var size = window.size()
    var app = App[WxStyleState](
        WxStyleState(),
        Rect(0.0, 0.0, size.width, size.height),
    )
    app.run_with_clipboard(window, renderer, clipboard)
