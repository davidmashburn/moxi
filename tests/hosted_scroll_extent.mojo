"""Unit tests for hosted native scroll content height conversion."""

from moxi import Float32, Rect, test_check
from moxi.hosted_component import hosted_native_scroll_content_height


def main() raises:
    var top = Float32(62.0)
    var bottom = Float32(34.0)
    var host_height = Float32(874.0)
    var layout_height = host_height - top - bottom
    var bounds = Rect(Float32(0.0), top, Float32(402.0), layout_height)

    var short_bottom = top + layout_height * Float32(0.4)
    test_check(
        hosted_native_scroll_content_height(bounds, bottom, short_bottom)
        == host_height
    )

    var overflow_bottom = top + layout_height + Float32(120.0)
    var expected_overflow = overflow_bottom + bottom + Float32(8.0)
    test_check(
        abs(
            hosted_native_scroll_content_height(bounds, bottom, overflow_bottom)
            - expected_overflow
        )
        < 0.001
    )

    var no_bottom_inset = Rect(Float32(0.0), Float32(0.0), Float32(844.0), Float32(369.0))
    test_check(
        hosted_native_scroll_content_height(no_bottom_inset, Float32(21.0), Float32(200.0))
        == Float32(390.0)
    )

    print("PASS hosted scroll extent conversion")