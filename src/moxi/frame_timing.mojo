"""Optional desktop frame instrumentation, from input dispatch to presentation."""

from std.ffi import external_call


def enabled() -> Bool:
    return external_call["moxi_window_timing_enabled", Int32]() != 0


def begin_dispatch(kind: Int):
    external_call["moxi_window_timing_begin_dispatch", NoneType](Int32(kind))


def end_dispatch():
    external_call["moxi_window_timing_end_dispatch", NoneType]()


def begin_scene():
    external_call["moxi_window_timing_begin_scene", NoneType]()


def end_scene():
    external_call["moxi_window_timing_end_scene", NoneType]()


def frame_ready():
    external_call["moxi_window_timing_frame_ready", NoneType]()


def cancel():
    external_call["moxi_window_timing_cancel", NoneType]()


def monotonic_ns() -> Int64:
    return external_call["moxi_benchmark_time_ns", Int64]()
