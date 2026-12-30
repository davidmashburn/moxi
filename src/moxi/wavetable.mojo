"""Single-cycle audio output. Publish replaces the complete cycle atomically."""

from std.ffi import external_call


def publish(samples: SIMD[DType.float32, 128]):
    for index in range(128):
        external_call["signal_audio_set_sample", NoneType](Int32(index), samples[index])
    external_call["signal_audio_commit", NoneType]()


def start() -> Bool:
    return external_call["signal_audio_start", Int32]() != 0


def enable(playing: Bool) -> Bool:
    return external_call["signal_audio_enable", Int32](Int32(playing)) != 0


def stop():
    external_call["signal_audio_stop", NoneType]()


def write_wav(var path: String) -> Bool:
    return external_call["signal_audio_write_wav", Int32](path.as_c_string_span().ptr()) != 0
