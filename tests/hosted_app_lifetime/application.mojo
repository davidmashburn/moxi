"""Managed fixture for the portable host's C lifetime contract."""
from std.collections import List
from std.ffi import external_call
from std.memory import Pointer
from std.sys import align_of
from moxi.app_host import HostedApp, ACTION


struct App(HostedApp):
    # Exercise an alignment greater than the host's minimum block alignment.
    var aligned: SIMD[DType.float64, 8]
    var generation: Int32
    var value: String
    var values: List[Int]

    def __init__(out self):
        self.aligned = SIMD[DType.float64, 8](0)
        self.generation = external_call["moxi_test_constructed", Int32]()
        self.value = "Owned app payload long enough to require heap storage, retained until reset or teardown."
        self.values = List[Int](length=1, fill=1)

    def __deinit__(deinit self):
        var native = self.value.as_c_string_span()
        external_call["moxi_test_destroyed", NoneType](self.generation, native.ptr())

    def frame(mut self, width: Float32, height: Float32, top_inset: Float32,
              bottom_inset: Float32, dt: Float32) -> Bool:
        var native = self.value.as_c_string_span()
        external_call["moxi_test_observed", NoneType](
            UInt(Pointer(to=self)), Int64(align_of[Self]()), self.generation,
            native.ptr(), Int32(len(self.values)),
        )
        return False

    def input(mut self, kind: Int32, id: Int32, x: Float32, y: Float32):
        if kind == ACTION:
            self.value += " updated"
            self.values.append(Int(id))
