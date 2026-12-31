"""Compile-time desktop services selected by the host build."""

from std.sys.defines import get_defined_int
from .host_capabilities import DESKTOP_BACKEND
from .backend import BACKEND_MACOS_APPKIT

# Hosted cross-compiles can use a macOS compilation target without linking
# the desktop presenter. Development tools and Metal are optional objects.
comptime HAS_APPKIT = (
    DESKTOP_BACKEND == BACKEND_MACOS_APPKIT
    and not get_defined_int["MOXI_PORTABLE_HOST", 0]()
    and not get_defined_int["MOXI_CANVAS_HOST", 0]()
)
comptime HAS_WINDOW_INSTANCES = HAS_APPKIT
comptime HAS_MENU_COMMANDS = HAS_APPKIT
comptime HAS_DESKTOP_DEVELOPMENT = HAS_APPKIT and get_defined_int["MOXI_DESKTOP_DEVELOPMENT", 0]() != 0
comptime HAS_ACCELERATED_WINDOW = HAS_APPKIT and get_defined_int["MOXI_DESKTOP_METAL", 1]() != 0
