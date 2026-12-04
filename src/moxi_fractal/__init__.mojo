"""Source package for the interactive line-fractal application."""

from .fractal import (
    FRACTAL_CANVAS_HEIGHT,
    FRACTAL_CANVAS_ID,
    FRACTAL_CANVAS_WIDTH,
    FRACTAL_SCROLL_ID,
    FRACTAL_DEPTH_UP_ID,
    FRACTAL_GUIDES_ID,
    FRACTAL_GROUP_CLASSIC,
    FRACTAL_GROUP_EXPERIMENT,
    FRACTAL_PRESET_BUTTON_BASE,
    FRACTAL_PRESET_COUNT,
    FractalCanvasPainter,
    FractalGeometry,
    FractalSegment,
    FractalState,
    fractal_preset_group,
    fractal_preset_geometry,
    fractal_preset_name,
)
from .fixtures import (
    FractalBenchmarkFixture,
    canonical_fractal_cases,
    canonical_fractal_depths,
    canonical_fractal_preset_ids,
)
