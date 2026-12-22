"""JNI entry point for CounterActivity.increment(int) on Android arm64."""
from std.ffi import external_call


@export
def Java_org_moxi_probe_CounterActivity_increment(
    env: UInt, activity_class: UInt, value: Int32
) abi("C") -> Int32:
    # JNIEnv* and jclass are opaque, pointer-sized arguments. Never dereference
    # or retain them. Link the same object that the Android compiler probe checks.
    return external_call["moxi_mobile_increment", Int32](value)
