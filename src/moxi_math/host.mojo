"""Math font discovery and presentation services for hosted editors."""

from std.ffi import external_call
from moxi.apple_bundle import ios_bundle_resource_path
from moxi.event import MOD_COMMAND
from .view import MathEditor


def default_math_font_path() raises -> String:
    for stem in ["STIXTwoMath-Regular.otf", "STIXTwoMath-Regular"]:
        var bundled = ios_bundle_resource_path(stem)
        if bundled != "":
            return bundled
    return "assets/math/STIXTwoMath-Regular.otf"


def publish_keymap(editor: MathEditor):
    external_call["moxi_math_keymap_begin", NoneType]()
    for key in String("acvx").codepoints():
        external_call["moxi_math_keymap_add", NoneType](
            Int32(ord(String(key))), Int32(MOD_COMMAND),
        )
    for binding in editor.keymap.bindings:
        external_call["moxi_math_keymap_add", NoneType](
            Int32(binding.key), Int32(binding.modifiers),
        )


def flush_math_scene():
    external_call["moxi_host_math_flush", NoneType]()


def capture_math_scene(var path: String) raises:
    if external_call["moxi_math_capture", Int32](path.as_c_string_span().ptr()) == 0:
        raise Error("Live native capture failed")
