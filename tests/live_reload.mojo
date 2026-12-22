"""Native integration contract for the editable Mojo module ABI."""

from std.ffi import external_call
from std.tempfile import TemporaryDirectory

from moxi import test_check


def main() raises:
    with TemporaryDirectory() as root:
        _check_live_reload(root + "/moxi-live-contract.dylib")


def _check_live_reload(var output: String) raises:
    var source = "examples/editable_showcase.mojo"
    var c_source = source.as_c_string_span()
    var c_output = output.as_c_string_span()
    test_check(
        external_call["moxi_dev_build_live_script", Int32](
            c_source.ptr(),
            c_output.ptr(),
        ) != 0
    )
    test_check(
        external_call["moxi_dev_load_live_script", Int32](c_output.ptr()) != 0
    )
    test_check(
        external_call["moxi_dev_render_live_script", Int32](
            24.0,
            32.0,
            640.0,
            320.0,
        ) > 0
    )
    external_call["moxi_dev_clear_live_script", NoneType]()
    print("Moxi live-reload contract passed")
