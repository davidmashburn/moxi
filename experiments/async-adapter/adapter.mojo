"""Native Mojo experiment. Only the headless host sees an App or request handle."""

from std.atomic import Atomic
from std.collections import List
from std.memory import Pointer
from std.memory.alloc import alloc, dealloc, Layout
from std.runtime._asyncrt import create_task, TaskGroup
from std.time import perf_counter_ns, sleep
from moxi import RequestHandle, TASK_COMPLETED
from scenarios import CompletionDriver, DeterministicDriver, ScenarioApp, run_scenarios


# One stable mailbox per fixture task id. Positive values are ASCII replies.
comptime Slot = Pointer[Int64, MutUntrackedOrigin]
comptime CAPACITY = 7
comptime EMPTY = Int64(0)
comptime PARKED = Int64(-1)
comptime RELEASED = Int64(-2)
comptime EXPIRED = Int64(-3)
comptime FRAME_SECONDS = Float32(0.001)
comptime WATCHDOG_NS = 2_000_000_000


async def operation(slot: Slot, payload: Int64) -> Int64:
    # This child occupies a runtime worker. Its parent can suspend at await.
    var start = perf_counter_ns()
    Atomic[Int64].store(slot, PARKED)
    while Atomic[Int64].load(slot) != RELEASED:
        if perf_counter_ns() - start > WATCHDOG_NS:
            return EXPIRED
        sleep(0.001)
    return payload


async def publish(slot: Slot, payload: Int64):
    var job = create_task(operation(slot, payload))
    var result = await job
    Atomic[Int64].store(slot, result)


def pump_until_change(mut app: ScenarioApp, slot: Slot, previous: Int64) raises -> Int64:
    """Fixture host loop. Only a single atomic load is needed per frame."""
    var start = perf_counter_ns()
    while True:
        var value = Atomic[Int64].load(slot)
        if value != previous:
            return value
        if perf_counter_ns() - start > WATCHDOG_NS:
            raise Error("Timed out waiting for AsyncRT")
        # Pace this headless harness like WindowBackend.wait_for_work.
        # The host never waits on a task in order to dispatch a frame.
        _ = app.tick(FRAME_SECONDS)
        sleep(Float64(FRAME_SECONDS))


struct NativeDriver(CompletionDriver):
    var slots: Slot
    var groups: List[TaskGroup]

    def __init__(out self, slots: Slot):
        self.slots = slots
        # AsyncRT retains group addresses. Reserve all space before launch,
        # and never reuse a finished group or construct an unused one.
        self.groups = List[TaskGroup](capacity=CAPACITY)

    def slot(self, handle: RequestHandle) raises -> Slot:
        if handle.task_id < 1 or handle.task_id > CAPACITY:
            raise Error("Unexpected task id in bounded replay")
        return self.slots.unsafe_offset(handle.task_id - 1)

    def start(mut self, mut app: ScenarioApp, handle: RequestHandle, payload: String) raises:
        var slot = self.slot(handle)
        var bytes = payload.as_bytes()
        if len(bytes) != 1 or bytes[0] == 0 or Atomic[Int64].load(slot) != EMPTY:
            raise Error("Expected fresh mailbox and one-byte fixture payload")
        if len(self.groups) >= CAPACITY:
            raise Error("Too many jobs for stable task-group storage")
        self.groups.append(TaskGroup())
        self.groups[len(self.groups) - 1].create_task(publish(slot, Int64(bytes[0])))
        if pump_until_change(app, slot, EMPTY) != PARKED:
            raise Error("Operation did not park")
        var before = app.component.frame_count
        _ = app.tick(FRAME_SECONDS)
        if app.component.frame_count != before + 1 or Atomic[Int64].load(slot) != PARKED:
            raise Error("No host progress while the child was gated")

    def finish(
        mut self, mut app: ScenarioApp, handle: RequestHandle,
    ) raises -> Bool:
        var slot = self.slot(handle)
        if Atomic[Int64].load(slot) != PARKED:
            raise Error("Operation finished before host release")
        Atomic[Int64].store(slot, RELEASED)
        var result = pump_until_change(app, slot, RELEASED)
        if result <= 0 or result > 127:
            raise Error("Missing worker result")
        var data: List[UInt8] = [UInt8(result)]
        return app.complete_request(handle, TASK_COMPLETED, String(from_utf8_lossy=data[:]))


def main() raises:
    print("Deterministic")
    var baseline = DeterministicDriver()
    run_scenarios(baseline)

    print("Native AsyncRT")
    var storage = alloc(Layout[Int64](count=CAPACITY))
    for i in range(CAPACITY):
        storage.unsafe_ptr().unsafe_offset(i).unsafe_write(copy=EMPTY)
    var driver = NativeDriver(storage.unsafe_ptr().unsafe_origin_cast[MutUntrackedOrigin]())
    try:
        run_scenarios(driver)
    finally:
        # Even on failure the child watchdog lets every task leave its gate.
        # Join outside event dispatch, before releasing any mailbox.
        for i in range(len(driver.groups)):
            driver.groups[i].wait()
        print("Joined AsyncRT jobs:", len(driver.groups))
        dealloc(storage^)
