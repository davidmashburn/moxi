"""Headless session checks, including writer/reader modes for separate processes."""
from std.collections import List, Optional
from std.os import getenv
from std.testing import assert_equal, assert_true
from std.tempfile import TemporaryDirectory
from moxi import App, Rect
from moxi.authoring import HandlerHost
from moxi.session_file import session_decode, session_encode
from model import Branch, Workbench, positions
from oracle import COLUMN_SEPARATOR, expect, read_table
from session import AllocationSession, restore_workbench, save_workbench

comptime MODE_WRITE = "write"
comptime MODE_READ = "read"
comptime MODE_CHECK = "check"


def long_reason() -> String:
    var result = String("Decision: retain an unmet preference.\n")
    for i in range(128):
        result += String(i) + ": 庭と木々 — café é 😀 / Pip still short 1; revisit \"play\" \\ next.\t\n"
    return result + "Final line: preserve every codepoint.\n"


def fixture() -> Workbench:
    var work = Workbench()
    work.switch_page()
    work.explain("Earlier Orchard decision — Fern met; Ash and Pip still object.")
    work.promote()
    work.fern()
    work.resize()
    work.shift()
    work.select_next()
    work.select_next()
    work.explain(long_reason())
    work.promote()
    work.switch_page()
    work.fern()
    work.ash()
    work.pip()
    work.resize()
    work.shift()
    work.select_next()
    work.explain("Unfinished negotiation\n新しい草案 🪴; keep this separately.\n")
    return work^


def fingerprint(work: Workbench) raises -> String:
    return session_encode(AllocationSession(work))


def verify_loaded(work: Workbench) raises:
    assert_equal(fingerprint(work), fingerprint(fixture()))
    assert_true(work.editing and work.can_undo)
    assert_equal(work.supply, 12)
    assert_equal(work.transfer, 0)
    assert_equal(work.selected.index, Branch.ORCHARD.index)
    assert_equal(work.rationale, String("Unfinished negotiation\n新しい草案 🪴; keep this separately.\n"))
    var decision = work.decision.value()
    assert_equal(decision.reason, long_reason())
    assert_true(decision.reason.byte_length() > 8192)
    assert_equal(decision.uses.counts(), String("5 gardens   /   5 grove   /   3 play"))
    assert_equal(positions(decision.uses, decision.minimums), String("Fern met   /   Ash met   /   Pip short 1"))
    assert_equal(work.previous.value().branch.index, Branch.ORCHARD.index)
    var app = App(HandlerHost(work), Rect(0, 0, 760, 690))
    _ = expect(app, "Commons    |    4 gardens   /   4 grove   /   4 play    |    Fern short 2   /   Ash short 2   /   Pip short 1")
    _ = expect(app, "Commons    |    5 gardens   /   5 grove   /   3 play")
    _ = expect(app, long_reason())
    _ = expect(app, "Fern met   /   Ash met   /   Pip short 1")
    var resumed = work
    resumed.undo()
    assert_equal(resumed.decision.value().reason, work.previous.value().reason)
    assert_equal(resumed.rationale, work.rationale)
    assert_equal(resumed.transfer, work.transfer)
    var undone = fingerprint(resumed)
    var reopened_undo = session_decode[AllocationSession](undone).workbench()
    assert_equal(fingerprint(reopened_undo), undone)
    reopened_undo.undo()
    assert_equal(fingerprint(reopened_undo), undone)
    resumed.undo()
    assert_equal(fingerprint(resumed), undone)
    resumed.explain("   \n\t")
    resumed.promote()
    assert_equal(resumed.decision.value().reason, work.previous.value().reason)


def interrupted_promotion(path: String) raises:
    var work = fixture()
    work.switch_page()
    var padding = String(chr(0x3000), "\t\n", chr(0xA0), chr(0x202F))
    work.explain(padding)
    save_workbench(work, path)
    var reopened = Workbench()
    assert_true(restore_workbench(reopened, path))
    assert_equal(reopened.rationale, padding)
    var before = fingerprint(work)
    reopened.promote()
    assert_true(fingerprint(reopened) == before, "Blank draft displaced promotion history")
    var app = App(HandlerHost(reopened), Rect(0, 0, 760, 690))
    _ = expect(app, "Promote Orchard", False)
    reopened.undo()
    assert_equal(reopened.decision.value().reason, work.previous.value().reason)

    var reason = padding + long_reason() + padding
    reopened.explain(reason)
    reopened.promote()
    save_workbench(reopened, path)
    var next = Workbench()
    assert_true(restore_workbench(next, path))
    assert_equal(next.decision.value().reason, reason)
    next.undo()
    assert_equal(next.decision.value().reason, work.previous.value().reason)
    assert_equal(next.rationale, reason)
    print("PASS interrupted promotion: blank draft, previous decision and padded Unicode reason")


def static_rows() raises:
    var rows = read_table()
    var opening = Workbench()
    var app = App(HandlerHost(opening), Rect(0, 0, 760, 690))
    for i in range(3):
        _ = expect(app, rows[i])
    opening.fern()
    opening.resize()
    opening.shift()
    app = App(HandlerHost(opening), Rect(0, 0, 760, 690))
    for i in range(3, 6):
        _ = expect(app, rows[i])
    var frozen = fixture().decision.value()
    var commons = rows[5].split(COLUMN_SEPARATOR)
    assert_equal(frozen.uses.counts(), String(commons[1]))
    assert_equal(positions(frozen.uses, frozen.minimums), String(commons[2]))
    print("PASS static oracle: six count rows and 18 owner outcomes")


def state_grid() raises:
    var cases = 0
    for supply in range(2):
        for transfer in range(2):
            for goals in range(8):
                for branch in range(3):
                    for page in range(2):
                        var work = Workbench()
                        if supply:
                            work.resize()
                        if transfer:
                            work.shift()
                        if goals & 1:
                            work.fern()
                        if goals & 2:
                            work.ash()
                        if goals & 4:
                            work.pip()
                        for _ in range(branch):
                            work.select_next()
                        if page:
                            work.switch_page()
                        work.explain("Draft café\n庭 😀")
                        var encoded = fingerprint(work)
                        var decoded = session_decode[AllocationSession](encoded).workbench()
                        assert_equal(fingerprint(decoded), encoded)
                        cases += 1
    assert_equal(cases, 192)
    print("PASS working-state grid:", cases)


def reject_file(path: String, source: String, mut live: Workbench) raises:
    with open(path, "w") as file:
        file.write(source)
    var before = fingerprint(live)
    var rejected = False
    try:
        _ = restore_workbench(live, path)
    except:
        rejected = True
    assert_true(rejected, "Accepted invalid allocation packet")
    assert_equal(fingerprint(live), before)
    with open(path, "r") as file:
        assert_equal(file.read(), source)


def invalid_packets(path: String) raises:
    var live = fixture()
    var base = fingerprint(live)
    var invalid = List[String]([
        "", "{", "{}", "[]", "null", base + "false",
        base.replace('"version":1', '"version":2'),
        base.replace('"version":1', '"version":1,"version":1'),
        base.replace('"supply":12', '"supply":14'),
        base.replace('"supply":12', '"supply":true'),
        base.replace('"supply":12', '"supply":1.2'),
        base.replace('"transfer":0', '"transfer":-1'),
        base.replace('"selected":0', '"selected":3'),
        base.replace('"goals":[6,6,5]', '"goals":[6,6]'),
        base.replace('"goals":[6,6,5]', '"goals":[6,6,6]'),
        base.replace('"editing":true', '"editing":null'),
        base.replace('"editing":true', '"editing":1'),
        base.replace('"rationale":', '"rationale":null,"duplicate":'),
        base.replace('"counts":[5,5,3]', '"counts":[5,5,4]'),
        base.replace('"counts":[5,5,3]', '"counts":[5,4,3]'),
        base.replace('"branch":2', '"branch":9'),
        base.replace('"minimums":[5,5,4]', '"minimums":[5,5,-1]'),
        base.replace('"can_undo":true', '"can_undo":null'),
    ])
    for source in invalid:
        assert_true(source != base)
        reject_file(path, source, live)
    var saved = AllocationSession(live)
    var current = session_encode(saved.history[0].value())
    var previous = session_encode(saved.history[1].value())
    reject_file(path, base.replace(current, "null"), live)
    var completed_undo = base.replace('"can_undo":true', '"can_undo":false')
    reject_file(path, completed_undo, live)
    reject_file(path, completed_undo.replace(current, "null"), live)
    reject_file(path, completed_undo.replace(previous, "null"), live)
    reject_file(path, base.replace(session_encode(long_reason()), session_encode(String("   \n"))), live)
    reject_file(path, base.replace('"branch":0', '"branch":8'), live)
    reject_file(path, base.replace("," + previous, ""), live)
    save_workbench(live, path)
    var before_file: String
    with open(path, "r") as file:
        before_file = file.read()
    var invalid_work = live
    invalid_work.supply = 99
    var rejected = False
    try:
        save_workbench(invalid_work, path)
    except:
        rejected = True
    assert_true(rejected)
    with open(path, "r") as file:
        assert_equal(file.read(), before_file)
    print("PASS invalid packets:", len(invalid) + 7, "; live session and source bytes retained")


def main() raises:
    var mode = getenv("MOXI_ALLOCATION_SESSION_MODE", MODE_CHECK)
    var path = getenv("MOXI_ALLOCATION_SESSION_PATH", "")
    if mode == MODE_WRITE:
        assert_true(path != "", "Writer needs an explicit output path")
        save_workbench(fixture(), path)
        print("PASS writer saved working negotiation and two frozen decisions")
    elif mode == MODE_READ:
        assert_true(path != "", "Reader needs an explicit input path")
        var restored = Workbench()
        assert_true(restore_workbench(restored, path))
        verify_loaded(restored)
        print("PASS fresh reader: Unicode reason, working edits, frozen minima and undo")
    elif mode == MODE_CHECK:
        static_rows()
        state_grid()
        # TemporaryDirectory suppresses errors on exit in the locked runtime.
        var failure = Optional[Error]()
        with TemporaryDirectory() as directory:
            try:
                var file = String(directory, "/session.json")
                var live = fixture()
                var before = fingerprint(live)
                assert_true(not restore_workbench(live, file))
                assert_equal(fingerprint(live), before)
                save_workbench(live, file)
                var restored = Workbench()
                assert_true(restore_workbench(restored, file))
                verify_loaded(restored)
                invalid_packets(file)
                interrupted_promotion(file)
            except error:
                failure = error^
        if failure:
            raise failure.take()
        print("PASS allocation sessions (headless)")
    else:
        raise Error("Unknown allocation session check mode")
