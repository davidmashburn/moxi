"""SVG scene serializer for Web-compatible previews and visual docs."""

from .label_font import LABEL_FONT
from .scene import (
    SCENE_CLIP,
    SCENE_IMAGE,
    SCENE_LINEAR_GRADIENT,
    SCENE_LINE,
    SCENE_PATH,
    SCENE_POP_CLIP,
    SCENE_POP_LAYER,
    SCENE_PUSH_LAYER,
    SCENE_RECT,
    SCENE_ROUNDED_RECT,
    SCENE_TEXT,
    Scene,
    SceneCommand,
    SceneRenderer,
)
from .style import Color


def _svg_escape(value: String) -> String:
    """Escape text nodes so arbitrary plot labels remain valid XML."""
    var result = String("")
    for index in range(value.count_codepoints()):
        var glyph = String(value[codepoint=index:index + 1])
        if glyph == "&":
            result += "&amp;"
        elif glyph == "<":
            result += "&lt;"
        elif glyph == ">":
            result += "&gt;"
        elif glyph == chr(34):
            result += "&quot;"
        elif glyph == chr(39):
            result += "&apos;"
        else:
            result += glyph
    return result


def _svg_color(color: Color) -> String:
    return String(
        "rgba(",
        Int(color.red * 255.0),
        ",",
        Int(color.green * 255.0),
        ",",
        Int(color.blue * 255.0),
        ",",
        color.alpha,
        ")",
    )


struct SvgSceneRenderer(SceneRenderer):
    """Serialize portable scene commands to SVG without a browser dependency."""

    var width: Int
    var height: Int
    var output: String
    var frame_count: Int
    var translate_lines: Bool
    var translate_text: Bool
    var circle_symbol_paths: Bool
    var clip_depth: Int
    var clip_count: Int
    var layer_depth: Int

    def __init__(out self, width: Int = 640, height: Int = 480, *, circle_symbol_paths: Bool = False, translate_text: Bool = False, translate_lines: Bool = False):
        self.translate_lines = translate_lines
        self.translate_text = translate_text
        self.circle_symbol_paths = circle_symbol_paths
        self.width = width if width > 0 else 1
        self.height = height if height > 0 else 1
        self.output = ""
        self.frame_count = 0
        self.clip_depth = 0
        self.clip_count = 0
        self.layer_depth = 0

    def begin_scene(mut self) raises:
        self.output = String(
            "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"",
            self.width,
            "\" height=\"",
            self.height,
            "\" viewBox=\"0 0 ",
            self.width,
            " ",
            self.height,
            "\">",
        )
        self.clip_depth = 0
        self.clip_count = 0
        self.layer_depth = 0

    def draw_scene_command(mut self, command: SceneCommand) raises:
        if command.kind == SCENE_RECT or command.kind == SCENE_LINEAR_GRADIENT:
            self.output += String(
                "<rect x=\"",
                command.bounds.x,
                "\" y=\"",
                command.bounds.y,
                "\" width=\"",
                command.bounds.width,
                "\" height=\"",
                command.bounds.height,
                "\" fill=\"",
                _svg_color(command.fill),
                "\" opacity=\"",
                command.opacity,
                "\"/> ",
            )
        elif command.kind == SCENE_ROUNDED_RECT:
            var radius = command.corner_radius
            if (self.circle_symbol_paths and radius > 0 and command.bounds.width == 2 * radius
                and command.bounds.height == command.bounds.width):
                # SVG symbol renderers draw a circle as two arcs and apply opacity
                # to the completed path. Both affect antialiasing at small sizes.
                var fill = command.fill
                var opacity = fill.alpha * command.opacity
                fill.alpha = 1
                self.output += String(
                    "<path transform=\"translate(", command.bounds.x + radius, ",", command.bounds.y + radius,
                    ")\" d=\"M", radius, ",0A", radius, ",", radius, ",0,1,1,-", radius,
                    ",0A", radius, ",", radius, ",0,1,1,", radius, ",0\" fill=\"", _svg_color(fill),
                    "\" opacity=\"", opacity, "\"/> ",
                )
                return
            self.output += String(
                "<rect x=\"",
                command.bounds.x,
                "\" y=\"",
                command.bounds.y,
                "\" width=\"",
                command.bounds.width,
                "\" height=\"",
                command.bounds.height,
                "\" rx=\"",
                command.corner_radius,
                "\" fill=\"",
                _svg_color(command.fill),
                "\" opacity=\"",
                command.opacity,
                "\"/> ",
            )
        elif command.kind == SCENE_LINE:
            var start = command.point_start
            var end = command.point_end
            var position = String("x1=\"", start.x, "\" y1=\"", start.y, "\" x2=\"", end.x, "\" y2=\"", end.y)
            if self.translate_lines:
                position = String("transform=\"translate(", start.x, ",", start.y, ")\" x2=\"", end.x - start.x, "\" y2=\"", end.y - start.y)
            self.output += String(
                "<line ", position,
                "\" stroke=\"",
                _svg_color(command.stroke),
                "\" stroke-width=\"",
                command.stroke_width,
                "\" opacity=\"",
                command.opacity,
                "\"/> ",
            )
        elif command.kind == SCENE_TEXT:
            var style = ""
            if command.has_text_style:
                style = String(
                    " font-family=\"",
                    "monospace" if command.text_style.family == LABEL_FONT else _svg_escape(command.text_style.family),
                    "\" font-size=\"",
                    command.text_style.size,
                    "\" font-weight=\"",
                    command.text_style.weight,
                    "\" font-style=\"",
                    "italic" if command.text_style.italic else "normal",
                    "\" text-anchor=\"",
                    "middle" if command.text_style.align == 2 else ("end" if command.text_style.align == 3 else "start"),
                    "\" dominant-baseline=\"",
                    "middle" if command.text_style.baseline == 2 else ("hanging" if command.text_style.baseline == 3 else "alphabetic"),
                    "\" direction=\"",
                    "rtl" if command.text_style.direction == 3 else "ltr",
                    "\"",
                )
            # SVG normally trims and collapses spaces that the scene measured.
            if command.text.startswith(" ") or command.text.endswith(" ") or "  " in command.text:
                style += " xml:space=\"preserve\""
            var x = command.bounds.x
            var y = command.bounds.y + command.bounds.height
            # At a translated origin, Chromium rounds native text selection
            # highlights the same way as Vega's translated SVG labels.
            var position = String("x=\"", x, "\" y=\"", y, "\"")
            if self.translate_text:
                position = String("transform=\"translate(", x, ",", y, ")\"")
            self.output += String(
                "<text ", position, " fill=\"",
                _svg_color(command.fill),
                "\" opacity=\"",
                command.opacity,
                "\"",
                style,
                ">",
                _svg_escape(command.text),
                "</text>",
            )
        elif command.kind == SCENE_PATH:
            var path_data = command.path_data
            if command.has_typed_path:
                path_data = command.typed_path.svg_data()
            self.output += String(
                "<path d=\"",
                path_data,
                "\" fill=\"",
                _svg_color(command.fill),
                "\" fill-rule=\"evenodd\" clip-rule=\"evenodd\" stroke=\"",
                _svg_color(command.stroke),
                "\" stroke-width=\"",
                command.stroke_width,
                "\" opacity=\"",
                command.opacity,
                "\"/> ",
            )
        elif command.kind == SCENE_IMAGE:
            # Keep an observable placeholder until image resources have a
            # shared serialization contract.
            self.output += String(
                "<rect x=\"",
                command.bounds.x,
                "\" y=\"",
                command.bounds.y,
                "\" width=\"",
                command.bounds.width,
                "\" height=\"",
                command.bounds.height,
                "\" fill=\"",
                _svg_color(command.fill),
                "\" opacity=\"",
                command.opacity * 0.35,
                "\"/> ",
            )
        elif command.kind == SCENE_CLIP:
            self.clip_depth += 1
            # Sibling clips can share a depth, but each definition needs its own ID.
            self.clip_count += 1
            self.output += String(
                "<clipPath id=\"moxi-clip-",
                self.clip_count,
                "\"><rect x=\"",
                command.bounds.x,
                "\" y=\"",
                command.bounds.y,
                "\" width=\"",
                command.bounds.width,
                "\" height=\"",
                command.bounds.height,
                "\"/></clipPath><g clip-path=\"url(#moxi-clip-",
                self.clip_count,
                ")\">")
        elif command.kind == SCENE_POP_CLIP:
            if self.clip_depth > 0:
                self.output += "</g>"
                self.clip_depth -= 1
        elif command.kind == SCENE_PUSH_LAYER:
            self.layer_depth += 1
            if command.offscreen:
                self.output += String(
                    "<g opacity=\"",
                    command.opacity,
                    "\" style=\"isolation:isolate\">")
            else:
                self.output += String("<g opacity=\"", command.opacity, "\">")
        elif command.kind == SCENE_POP_LAYER:
            if self.layer_depth > 0:
                self.output += "</g>"
                self.layer_depth -= 1

    def end_scene(mut self) raises:
        self.output += "</svg>"
        self.frame_count += 1

    def render_scene(mut self, scene: Scene) raises:
        self.begin_scene()
        for index in range(scene.count()):
            self.draw_scene_command(scene.command(index))
        self.end_scene()

    def markup(self) -> String:
        return self.output
