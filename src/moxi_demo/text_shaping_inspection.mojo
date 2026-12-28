"""Inspection screens for text-shaping lessons (desktop CLI metrics as UI)."""

from moxi.host_text import inspect_system_text, inspect_font_text
from moxi.geometry import Rect
from moxi.hosted_component import HostedComponentState
from moxi.scenarios import canonical_text_coretext_fixture
from moxi.style import default_label_style
from moxi.column_view import ColumnView
from moxi_demo.text_shaping_lesson import (
    CORETEXT_LESSON_DIRECTION,
    HARFBUZZ_LESSON_DIRECTION,
    format_coretext_lesson_summary,
    format_harfbuzz_lesson_summary,
    coretext_lesson_status_host_label,
    harfbuzz_lesson_status_host_label,
    harfbuzz_lesson_sample,
)


comptime SHAPING_TITLE_ID = 1
comptime SHAPING_STATUS_ID = 2
comptime SHAPING_DETAIL_ID = 3


struct CoreTextInspection(HostedComponentState):
    def __init__(out self) raises:
        pass

    def build(self, bounds: Rect) -> ColumnView:
        var sample = canonical_text_coretext_fixture()
        var inspection = inspect_system_text(
            sample,
            default_label_style(),
            0.0,
            CORETEXT_LESSON_DIRECTION,
        )
        var wrap_width = bounds.width - 40.0
        if wrap_width < 0.0:
            wrap_width = 0.0
        var column = ColumnView(bounds, 20.0, 10.0)
        column.add_label(SHAPING_TITLE_ID, "CoreText shaping", 32.0)
        column.add_label(
            SHAPING_STATUS_ID,
            coretext_lesson_status_host_label(inspection[1]),
            0.0,
        )
        column.set_preferred_width(SHAPING_STATUS_ID, wrap_width)
        column.set_wrap(SHAPING_STATUS_ID)
        column.set_intrinsic_height(SHAPING_STATUS_ID)
        column.add_label(
            SHAPING_DETAIL_ID,
            format_coretext_lesson_summary(inspection[0], inspection[1]),
            0.0,
        )
        column.set_preferred_width(SHAPING_DETAIL_ID, wrap_width)
        column.set_wrap(SHAPING_DETAIL_ID)
        column.set_intrinsic_height(SHAPING_DETAIL_ID)
        column.add_label(4, sample, 0.0)
        column.set_preferred_width(4, wrap_width)
        column.set_wrap(4)
        column.set_intrinsic_height(4)
        column.layout()
        return column^


struct HarfBuzzInspection(HostedComponentState):
    def __init__(out self) raises:
        pass

    def build(self, bounds: Rect) -> ColumnView:
        var sample = harfbuzz_lesson_sample()
        var inspection = inspect_font_text(
            sample,
            default_label_style(),
            0.0,
            HARFBUZZ_LESSON_DIRECTION,
            ["MoxiTestPrimary", "MoxiTestFallback", "MoxiTestWide"], "tests/fixtures/fonts",
        )
        var wrap_width = bounds.width - 40.0
        if wrap_width < 0.0:
            wrap_width = 0.0
        var column = ColumnView(bounds, 20.0, 10.0)
        column.add_label(SHAPING_TITLE_ID, "HarfBuzz shaping", 32.0)
        column.add_label(
            SHAPING_STATUS_ID,
            harfbuzz_lesson_status_host_label(inspection[1]),
            0.0,
        )
        column.set_preferred_width(SHAPING_STATUS_ID, wrap_width)
        column.set_wrap(SHAPING_STATUS_ID)
        column.set_intrinsic_height(SHAPING_STATUS_ID)
        column.add_label(
            SHAPING_DETAIL_ID,
            format_harfbuzz_lesson_summary(inspection[0], inspection[1]),
            0.0,
        )
        column.set_preferred_width(SHAPING_DETAIL_ID, wrap_width)
        column.set_wrap(SHAPING_DETAIL_ID)
        column.set_intrinsic_height(SHAPING_DETAIL_ID)
        column.add_label(4, sample, 0.0)
        column.set_preferred_width(4, wrap_width)
        column.set_wrap(4)
        column.set_intrinsic_height(4)
        column.layout()
        return column^