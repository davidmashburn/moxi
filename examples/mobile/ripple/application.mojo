"""Select a Ripple Tank presentation for the portable host."""
from std.sys.defines import get_defined_int
from moxi.hosted_canvas_view import HostedCanvasView
from moxi_demo.ripple_app import RippleApp

comptime App = HostedCanvasView[RippleApp[get_defined_int["MOXI_DESKTOP_LAYOUT", 0]() == 0]]
