"""Editable appearance presets for chart surfaces, marks and interactions."""

from moxi.style import Color
from moxi.scene_text import SceneTextStyle, TEXT_ALIGN_CENTER


struct PlotInteractionColors(ImplicitlyCopyable):
    var selection: Color
    var crosshair: Color
    var hover: Color
    var tooltip_surface: Color
    var tooltip_text: Color
    var brush: Color
    var lasso: Color

    def __init__(out self):
        self.selection = Color(1.0, 0.8, 0.25, 0.95)
        self.crosshair = Color(0.9, 0.95, 1.0, 0.55)
        self.hover = Color(1.0, 1.0, 1.0, 0.9)
        self.tooltip_surface = Color(0.03, 0.04, 0.07, 0.92)
        self.tooltip_text = Color(0.95, 0.97, 1.0, 1.0)
        self.brush = Color(0.25, 0.65, 1.0, 0.20)
        self.lasso = Color(0.95, 0.75, 0.30, 0.95)


struct PlotTheme(ImplicitlyCopyable):
    """Use mark when declaring a layer to keep explicit color encodings intact."""

    var background: Color
    var grid: Color
    var axis: Color
    var mark: Color
    var corner_radius: Float32
    var linear_axis_rule: Optional[Color]
    var marker_diameter: Float32
    var selection_diameter: Float32
    var fit_scatter_symbols: Bool
    var restyle_selected_markers: Bool
    var title_style: Optional[SceneTextStyle]
    var label_style: Optional[SceneTextStyle]
    var interaction: PlotInteractionColors

    def __init__(out self):
        self.background = Color(0.07, 0.09, 0.14, 1.0)
        self.grid = Color(0.25, 0.30, 0.40, 0.45)
        self.axis = Color(0.75, 0.80, 0.90, 0.9)
        self.mark = Color(1.0, 0.45, 0.30, 1.0)
        self.corner_radius = 12.0
        self.linear_axis_rule = None
        self.marker_diameter = 6.0
        self.selection_diameter = 14.0
        self.fit_scatter_symbols = False
        self.restyle_selected_markers = False
        self.title_style = None
        self.label_style = None
        self.interaction = PlotInteractionColors()


def altair_plot_theme() -> PlotTheme:
    """A white chart with fine gray grid lines and muted blue data ink."""
    var theme = PlotTheme()
    theme.background = Color(1.0, 1.0, 1.0, 1.0)
    theme.grid = Color(221 / 255, 221 / 255, 221 / 255, 1.0)
    theme.axis = Color(0, 0, 0, 1.0)
    theme.mark = Color(76 / 255, 120 / 255, 168 / 255, 0.7)
    theme.interaction.selection = Color(228 / 255, 87 / 255, 86 / 255, 0.7)
    theme.interaction.crosshair = Color(0.25, 0.31, 0.38, 0.55)
    theme.interaction.hover = Color(0.12, 0.27, 0.45, 1.0)
    theme.interaction.tooltip_surface = Color(0.13, 0.17, 0.22, 0.96)
    theme.interaction.tooltip_text = Color(1.0, 1.0, 1.0, 1.0)
    theme.interaction.brush = Color(0.30, 0.47, 0.66, 0.20)
    theme.interaction.lasso = Color(0.64, 0.32, 0.08, 0.95)
    theme.linear_axis_rule = Color(136 / 255, 136 / 255, 136 / 255, 1)
    theme.fit_scatter_symbols = True
    theme.restyle_selected_markers = True
    theme.marker_diameter = 5.478  # Vega rounds the radius of a size-30 symbol to 2.739.
    theme.selection_diameter = 12.65  # Radius 6.325 for a size-160 symbol.
    theme.title_style = SceneTextStyle("sans-serif", 13, 700, align=TEXT_ALIGN_CENTER, anchored=True)
    theme.label_style = SceneTextStyle("sans-serif", 10, anchored=True)
    theme.corner_radius = 0.0
    return theme
