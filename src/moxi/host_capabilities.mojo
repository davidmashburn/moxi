"""Features linked into the portable host, selected by build wiring."""

from std.sys.defines import get_defined_int

comptime CANVAS_ONLY = get_defined_int["MOXI_CANVAS_HOST", 0]() != 0
comptime HAS_MATH_TYPESETTING = not CANVAS_ONLY
