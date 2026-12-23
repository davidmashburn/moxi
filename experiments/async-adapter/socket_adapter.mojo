"""Inherited AF_UNIX socketpairs; only the host accesses Moxi request handles."""

from std.atomic import Atomic
from std.collections import List
from std.ffi import external_call
from std.memory import Pointer
from std.memory.alloc import alloc, dealloc, Layout
from std.runtime._asyncrt import create_task, TaskGroup
from std.sys import argv
from std.time import perf_counter_ns, sleep
from moxi import Rect, RequestHandle, TASK_COMPLETED
from scenarios import CompletionDriver, ScenarioApp, ScenarioComponent, run_scenarios, _check, _check_delivery, _check_quiet
from adapter import Slot, EMPTY, PARKED, FRAME_SECONDS, pump_until_change

comptime JOBS_PER_WAVE = 9
comptime WAVES = 3
comptime CAPACITY = JOBS_PER_WAVE * WAVES
comptime SHUT_RDWR = Int32(2)
comptime CANCELLED = Int64(-4)
comptime FAILED = Int64(-5)
comptime BLOCKED_OBSERVATION_NS = 25_000_000
comptime DISCARD = "discard"
comptime SHUTDOWN = "shutdown"


async def receive(slot: Slot, fd: Int32) -> Int64:
    var byte = UInt8(0)
    Atomic[Int64].store(slot, PARKED)
    var count = external_call["recv", Int](fd, Pointer(to=byte), Int(1), Int32(0))
    if count == 0:
        return CANCELLED
    if count != 1:
        return FAILED
    return Int64(byte)


async def publish_socket(slot: Slot, fd: Int32):
    var job = create_task(receive(slot, fd))
    var result = await job
    Atomic[Int64].store(slot, result)


struct SocketDriver(CompletionDriver):
    var slots: Slot
    var fds: List[Int32]
    var groups: List[TaskGroup]
    var payloads: List[String]
    var mode: String
    var base: Int
    var cancelled: Int
    var blocked: Int
    var maximum_release_ns: Int

    def __init__(out self, slots: Slot, var fds: List[Int32], mode: String):
        self.slots = slots
        self.fds = fds^
        self.groups = List[TaskGroup](capacity=CAPACITY)
        self.payloads = List[String](capacity=CAPACITY)
        self.mode = mode
        self.base = 0
        self.cancelled = 0
        self.blocked = 0
        self.maximum_release_ns = 0

    def index(self, handle: RequestHandle) raises -> Int:
        var index = self.base + handle.task_id - 1
        _check(index >= 0 and index < CAPACITY, "Socket fixture task out of range")
        return index

    def start(mut self, mut app: ScenarioApp, handle: RequestHandle, payload: String) raises:
        var index = self.index(handle)
        var slot = self.slots.unsafe_offset(index)
        _check(Atomic[Int64].load(slot) == EMPTY, "Socket mailbox reused")
        _check(index == len(self.payloads), "Socket jobs launched out of fixture order")
        _check(len(payload.as_bytes()) == 1, "Expected a one-byte socket payload")
        self.payloads.append(payload)
        self.groups.append(TaskGroup())
        self.groups[len(self.groups) - 1].create_task(publish_socket(slot, self.fds[2 * index]))
        _check(pump_until_change(app, slot, EMPTY) == PARKED, "Reader did not park")
        # No peer sends bytes until finish. Observe the read pending while frames run.
        var start = perf_counter_ns()
        while perf_counter_ns() - start < BLOCKED_OBSERVATION_NS:
            _check(Atomic[Int64].load(slot) == PARKED, "Read completed without peer input")
            _ = app.tick(FRAME_SECONDS)
            sleep(Float64(FRAME_SECONDS))

    def finish(mut self, mut app: ScenarioApp, handle: RequestHandle) raises -> Bool:
        var index = self.index(handle)
        var slot = self.slots.unsafe_offset(index)
        _check(Atomic[Int64].load(slot) == PARKED, "Reader was not blocked")
        var current = app.request_is_current(handle)
        var release_start = perf_counter_ns()
        if not current and self.mode == SHUTDOWN:
            _check(external_call["shutdown", Int32](self.fds[2 * index], SHUT_RDWR) == 0,
                   "Socket shutdown failed")
            self.cancelled += 1
        else:
            if not current:
                # Discarding delivery does not cancel recv. Recover only after observing it.
                var start = perf_counter_ns()
                while perf_counter_ns() - start < BLOCKED_OBSERVATION_NS:
                    _check(Atomic[Int64].load(slot) == PARKED, "Discard control unexpectedly unblocked")
                    _ = app.tick(FRAME_SECONDS)
                    sleep(Float64(FRAME_SECONDS))
                self.blocked += 1
            var byte = self.payloads[index].as_bytes()[0]
            _check(external_call["send", Int](self.fds[2 * index + 1], Pointer(to=byte), Int(1), Int32(0)) == 1,
                   "Peer recovery write failed")
        var result = pump_until_change(app, slot, PARKED)
        self.maximum_release_ns = max(self.maximum_release_ns, perf_counter_ns() - release_start)
        if not current and self.mode == SHUTDOWN:
            _check(result == CANCELLED, "Shutdown did not complete recv with EOF")
        else:
            _check(result == Int64(self.payloads[index].as_bytes()[0]), "Peer byte did not complete recv")
        # Also offer a deliberately stale success after EOF; cancellation must not weaken gating.
        var payload = self.payloads[index]
        if result > 0:
            var bytes: List[UInt8] = [UInt8(result)]
            payload = String(from_utf8_lossy=bytes[:])
        return app.complete_request(handle, TASK_COMPLETED, payload)


def sibling(mut driver: SocketDriver) raises:
    var app = ScenarioApp(ScenarioComponent(), Rect(0.0, 0.0, 320.0, 180.0))
    var owner = app.create_request_scope()
    var retired = app.schedule_scoped_request(owner, 7, "retired", 60.0)
    var live = app.schedule_request(8, "unrelated sibling", 60.0)
    driver.start(app, retired, "s")
    driver.start(app, live, "b")
    _check(app.cancel_request_scope(owner), "Owner did not close")
    _check(not driver.finish(app, retired), "Retired request delivered")
    _check(app.request_is_current(live), "Transport cancellation retired sibling")
    _check(driver.finish(app, live), "Unrelated sibling was rejected")
    _check_delivery(app, live, 1, TASK_COMPLETED, "b")
    _check_quiet(app, 1)
    _check(app.pending_request_count() == 0, "Sibling left a request pending")
    print("Unrelated sibling delivered after owner transport cancellation")


def main() raises:
    var args = argv()
    _check(len(args) == 2 + 2 * CAPACITY, "Expected mode and inherited socketpairs for all waves")
    _check(args[1] == DISCARD or args[1] == SHUTDOWN, "Unknown socket mode")
    var fds = List[Int32](capacity=2 * CAPACITY)
    for i in range(2, len(args)):
        fds.append(Int32(Int(args[i])))
    var storage = alloc(Layout[Int64](count=CAPACITY))
    for i in range(CAPACITY):
        storage.unsafe_ptr().unsafe_offset(i).unsafe_write(copy=EMPTY)
    var driver = SocketDriver(storage.unsafe_ptr().unsafe_origin_cast[MutUntrackedOrigin](), fds^, args[1])
    var joined = 0
    var maximum_join_ns = 0
    try:
        for wave in range(WAVES):
            driver.base = wave * JOBS_PER_WAVE
            run_scenarios(driver)
            driver.base += 7
            sibling(driver)
            var start = perf_counter_ns()
            for i in range(joined, len(driver.groups)):
                driver.groups[i].wait()
            maximum_join_ns = max(maximum_join_ns, perf_counter_ns() - start)
            joined = len(driver.groups)
    finally:
        # A failed assertion must also release every started read before joining.
        for i in range(len(driver.groups)):
            _ = external_call["shutdown", Int32](driver.fds[2 * i], SHUT_RDWR)
        var start = perf_counter_ns()
        for i in range(joined, len(driver.groups)):
            driver.groups[i].wait()
        maximum_join_ns = max(maximum_join_ns, perf_counter_ns() - start)
        print("Join nanoseconds:", maximum_join_ns)
        print("Joined socket jobs:", len(driver.groups))
        print("Joined socket waves:", joined // JOBS_PER_WAVE)
        print("Shutdown reads:", driver.cancelled)
        print("Discard reads remained blocked:", driver.blocked)
        print("Maximum release nanoseconds:", driver.maximum_release_ns)
        # The child exits after these joins; the launcher's ExitStack closes its copies.
        dealloc(storage^)
