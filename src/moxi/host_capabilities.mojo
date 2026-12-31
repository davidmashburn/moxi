"""Features linked into the portable host, selected by build wiring."""

from std.sys.defines import get_defined_int
from std.sys.info import CompilationTarget
from .backend import (
    BACKEND_ANDROID, BACKEND_IOS, BACKEND_LINUX, BACKEND_MACOS_APPKIT,
    BACKEND_WEB, BackendCapabilities, backend_capabilities,
)

comptime CANVAS_ONLY = get_defined_int["MOXI_CANVAS_HOST", 0]() != 0
comptime HAS_MATH_TYPESETTING = not CANVAS_ONLY

comptime DESKTOP_BACKEND = BACKEND_LINUX + Int(CompilationTarget.is_macos()) * (
    BACKEND_MACOS_APPKIT - BACKEND_LINUX
)


# iOS uses the portable host with a linked CoreText adapter. GTK and
# browser/Android canvases have no CoreText symbols.
comptime HAS_CORETEXT = not CANVAS_ONLY and (
    DESKTOP_BACKEND == BACKEND_MACOS_APPKIT or get_defined_int["MOXI_PORTABLE_HOST", 0]() != 0
)


def host_backend() -> BackendCapabilities:
    """Describe the selected presenter, including hosted cross-compiles."""
    comptime if CANVAS_ONLY:
        comptime if get_defined_int["MOXI_WEB_HOST", 0]():
            return backend_capabilities(BACKEND_WEB)
        else:
            return backend_capabilities(BACKEND_ANDROID)
    elif get_defined_int["MOXI_PORTABLE_HOST", 0]():
        return backend_capabilities(BACKEND_IOS)
    else:
        return backend_capabilities(DESKTOP_BACKEND)


def host_text_layout() -> String:
    """Identify the layout service used for host UI text."""
    comptime if CANVAS_ONLY:
        return "host canvas + native fields"
    elif get_defined_int["MOXI_PORTABLE_HOST", 0]():
        return "CoreText shaping + bidi"
    elif DESKTOP_BACKEND == BACKEND_LINUX:
        return "Pango shaping + bidi"
    else:
        return "AppKit shaping + bidi"
