"""End-to-end tests use fresh journals, real ymo documents and Mojj expressions."""

from std.sys import argv
from std.ffi import external_call
from std.time import perf_counter_ns
from std.testing import assert_equal, assert_true, assert_raises
from moxi.accessibility import ACTION_PRESS
from moxi.event import Event, SemanticActionEvent, KeyEvent, KEY_TAB, KEY_ENTER
from moxi.event_replay import EventReplay, event_replay_from_json
from moxi.json import json_document_is_valid
from model import Scratchpad, Suggestion, STALE, APPLIED, DUPLICATE, INVALID, DENIED, RECOVERED
from proposer import answer, ADD
from panel import (
    Panel, SET_SEVEN, PROPOSE, ACCEPT, RESET, REOPEN, REJECT, METRIC_BASE,
    headless,
)
from model import ROOT, KIND, STREAM, SCRIPT, UNAVAILABLE
from panel import IDLE, SAVE_STATUS
from ymo.any import any_int
from ymo.doc import delete_edit, insert_any_edit
from ymo.journal import Journal, Request


def exercise(path: String, trace: EventReplay) raises -> List[String]:
    var app = Scratchpad(path)
    var panel = Panel()
    var packet = panel.frame(app.state())
    var snapshots = List[String]()
    assert_equal(app.left.to_json(), "[1,2,3,4,5]")
    assert_equal(app.metrics, ["15", "3", "11", "5"])
    var early = app.reducer.result()
    for i in range(len(trace.events)):
        var action = panel.dispatch(trace.events[i], packet.semantics)
        app.dispatch_visible(action, packet.semantics)
        packet = panel.frame(app.state())
        assert_true(packet.semantics.is_valid())
        var observation = app.observe(packet.semantics)
        assert_true(json_document_is_valid(observation))
        assert_true(path not in observation)
        assert_equal(app.left.to_json(), app.right.to_json())
        assert_equal(app.revision, Journal(path).head())
        for j in range(4):
            assert_equal(packet.semantics.node_for_id(METRIC_BASE + j).label, app.metrics[j])
        snapshots.append(String(observation, "|", headless(packet).checksum()))
        if i == 1:
            assert_true(app.pending)
        elif i == 2:
            assert_true(not app.pending and app.revision == 1)
        elif i == 4:
            assert_true(app.pending)
            assert_equal(app.left.to_json(), "[1,2,7,4,5]")
            assert_true(not app.complete(early))
            assert_equal(app.metrics, ["19", "3.8", "19", "7"])
        elif i == 5:
            assert_equal(app.diagnostic, STALE)
            assert_true(not app.pending and not app.extra)
        elif i == 7:
            assert_equal(app.diagnostic, APPLIED)
            assert_equal(app.extra, "95")
            assert_equal(app.left.to_json(), '[1,2,7,4,5,"sum of square"]')
            var approved = app.suggestion
            assert_equal(app.decide(approved, True), DUPLICATE)
        elif i == 8:
            assert_equal(app.revision, 3)
            assert_equal(app.extra, "95")
            assert_equal(packet.semantics.node_for_id(METRIC_BASE + 4).label, "95")
        elif i == 9:
            assert_equal(app.revision, 4)
            assert_equal(app.left.to_json(), "[1,2,3,4,5]")
            assert_true(not app.extra)
    return snapshots^


def refusal_and_retry(path: String) raises:
    var app = Scratchpad(path)
    app.dispatch(PROPOSE)
    var old = app.suggestion
    assert_equal(app.decide(old, False), DENIED)
    assert_true(app.bus.set_enabled(ADD, False))
    assert_equal(app.decide(old, True), DENIED)
    assert_true(not app.bus.pending_approval_token)
    assert_true(app.bus.set_enabled(ADD, True))
    assert_equal(app.decide(old, False), DENIED)
    var forged = old
    forged.operation = "grant_all"
    assert_equal(app.decide(forged, True), INVALID)
    forged = old
    forged.phrase = "uncompiled"
    assert_equal(app.decide(forged, True), INVALID)
    app.dispatch(REJECT)
    app.dispatch(PROPOSE)
    assert_equal(app.decide(old, True), DENIED)
    var canceled = app.suggestion
    var completion = app.reducer.result()
    app.dispatch(REOPEN)
    app.dispatch(PROPOSE)
    assert_true(not app.complete(completion))
    assert_equal(app.decide(canceled, True), STALE)
    assert_equal(Journal(path).head(), 1)
    assert_equal(app.right.to_json(), "[1,2,3,4,5]")
    var fresh = app.suggestion
    app.dispatch(ACCEPT)
    assert_equal(app.extra, "55")
    var restored = Scratchpad(path)
    assert_equal(restored.decide(fresh, True), DUPLICATE)
    fresh.phrase = "different bytes"
    with assert_raises():
        _ = restored.decide(fresh, True)
    assert_equal(Journal(path).head(), 2)
    assert_equal(restored.extra, "55")
    assert_equal(restored.left.any_length(), 6)


def delayed_script(path: String) raises:
    var app = Scratchpad(path)
    var panel = Panel()
    var packet = panel.frame(app.state())
    var observation = app.observe(packet.semantics)
    var delayed = app.proposer.start(app.revision, observation)
    assert_true("Shared scratchpad" in delayed.prompt and path not in delayed.prompt)
    app.dispatch(SET_SEVEN)
    assert_true(not app.reply(delayed, answer(delayed.revision)))
    assert_equal(app.diagnostic, STALE)
    var canceled = app.proposer.start(app.revision, app.left.to_json())
    app.dispatch(REOPEN)
    assert_true(not app.reply(canceled, answer(canceled.revision)))
    var old = app.proposer.start(app.revision, app.left.to_json())
    var fresh = app.proposer.start(app.revision, app.left.to_json())
    assert_true(not app.reply(old, answer(old.revision)))
    assert_true(not app.reply(fresh, answer(fresh.revision) + '{"approved":true}'))
    assert_equal(app.diagnostic, INVALID)
    assert_true(not app.pending)
    var forged = app.proposer.start(app.revision, app.left.to_json())
    var valid = answer(forged.revision)
    var grant = String(valid[byte=:valid.byte_length() - 1], ',"approved":true}')
    assert_true(json_document_is_valid(grant))
    assert_true(not app.reply(forged, grant))
    assert_true(not app.pending)
    for _ in range(64):
        app.dispatch(PROPOSE)
        assert_true(app.pending)
        app.dispatch(REJECT)
    assert_equal(app.proposer.requests.retained_count(), 0)
    assert_equal(app.proposer.requests.dropped_count(), 0)
    assert_equal(app.proposer.conversation.count(), 2)
    assert_equal(Journal(path).head(), 2)


def stale_writer(path: String) raises:
    var tab = Scratchpad(path)
    var peer = Scratchpad(path)
    tab.dispatch(PROPOSE)
    peer.dispatch(SET_SEVEN)
    tab.dispatch(ACCEPT)
    assert_equal(tab.diagnostic, STALE)
    assert_equal(tab.metrics, peer.metrics)
    tab.dispatch(PROPOSE)
    tab.dispatch(ACCEPT)
    peer.dispatch(RESET)
    assert_equal(peer.diagnostic, RECOVERED)
    assert_equal(peer.extra, "95")
    assert_equal(Journal(path).head(), 3)


def stale_receipt(path: String) raises:
    var a = Scratchpad(path)
    var b = Scratchpad(path)
    a.dispatch(PROPOSE)
    var suggestion = a.suggestion
    a.dispatch(ACCEPT)
    assert_equal(b.revision, 1)
    assert_equal(b.decide(suggestion, True), DUPLICATE)
    assert_equal(b.revision, 2)
    assert_equal(b.extra, "55")
    a.dispatch(RESET)
    assert_equal(b.decide(suggestion, True), DUPLICATE)
    assert_equal(b.revision, 3)
    assert_equal(b.extra, "")
    b.dispatch(PROPOSE)
    var other = b.suggestion
    var req = Request(STREAM, SCRIPT, other.command, other.body())
    var db = Journal(path)
    assert_equal(db.edit(req, 3, ROOT, KIND, [
        delete_edit(2, 1), insert_any_edit(2, any_int(7)),
    ]), 4)
    with assert_raises():
        _ = b.decide(other, True)
    assert_equal(db.head(), 4)
    b.reopen()
    assert_equal(b.left.to_json(), "[1,2,7,4,5]")
    assert_equal(b.extra, "")


def refuse_replaced_file(original: String, other: String) raises:
    var follower = Scratchpad(original)
    follower.dispatch(PROPOSE)
    assert_true(not follower.follow_once())
    assert_true(follower.pending)
    follower.path = other
    assert_true(follower.follow_once())
    assert_true(follower.offline and not follower.pending)
    assert_equal(follower.metrics[2], "19")


def diverged_history(dir: String) raises:
    var a = Scratchpad(dir + "/fork-a.db")
    var b = Scratchpad(dir + "/fork-b.db")
    assert_equal(a.workspace, b.workspace)
    a.dispatch(SET_SEVEN)
    a.dispatch(PROPOSE)
    b.dispatch(RESET)
    assert_equal(a.revision, b.revision)
    assert_true(a.history != b.history)
    refuse_replaced_file(a.path, b.path)
    a.path = b.path
    with assert_raises():
        a.dispatch(ACCEPT)
    with assert_raises():
        a.dispatch(RESET)
    assert_equal(Journal(b.path).head(), 2)
    b.reopen()
    assert_equal(b.left.to_json(), "[1,2,3,4,5]")
    print("PASS same workspace ID and revision with divergent histories")


def contended_workspace(var path: String) raises:
    var app = Scratchpad(path)
    var panel = Panel()
    for exclusive in range(2):
        app.dispatch(PROPOSE)
        var old = app.suggestion
        var packet = panel.frame(app.state())
        var lock = external_call["ymo_test_lock", Int](
            path.as_c_string_span().ptr(), app.workspace, exclusive
        )
        assert_true(lock > 0)
        try:
            var start = perf_counter_ns()
            if exclusive:
                assert_true(app.follow_once())
                assert_true(app.offline)
            else:
                # A competing writer permits reads, so recovery can reload.
                assert_true(not app.follow_once())
                app.dispatch_visible(ACCEPT, packet.semantics)
                assert_equal(app.diagnostic, RECOVERED)
                assert_true(not app.offline)
            var elapsed = Int(perf_counter_ns() - start) // 1_000_000
            print("contended main thread ms", elapsed)
            # Generous scheduling allowance. Catch the 2 s provider default.
            assert_true(elapsed < 1000)
            assert_true(not app.pending)
            assert_equal(app.revision, 1)
            assert_equal(app.metrics[2], "11")
            assert_equal(app.extra, "")
        finally:
            external_call["ymo_close", NoneType](lock)
        app.dispatch_visible(REOPEN, packet.semantics)
        assert_true(not app.offline)
        assert_equal(app.decide(old, True), STALE)
        assert_equal(Journal(path).head(), 1)
    app.dispatch(SET_SEVEN)
    assert_equal(app.revision, 2)
    print("PASS lock contention, preserved display, revoked approval and retry")


def unavailable_workspace(dir: String) raises:
    var path = dir + "/offline.db"
    var app = Scratchpad(path)
    var panel = Panel()
    app.dispatch(SET_SEVEN)
    app.dispatch(PROPOSE)
    var old = app.suggestion
    var delayed = app.reducer.result()
    var turn = app.proposer.start(app.revision, app.left.to_json())
    app.path = dir + "/missing.db"
    assert_true(app.follow_once())
    assert_true(app.offline and not app.pending)
    assert_true(not app.follow_once())
    assert_equal(app.decide(old, True), UNAVAILABLE)
    var packet = panel.frame(app.state())
    assert_equal(packet.semantics.node_for_id(SAVE_STATUS).label, "Offline")
    assert_equal(packet.semantics.node_for_id(METRIC_BASE + 2).label, "19")
    assert_true(packet.semantics.node_for_id(REOPEN).focused)
    for action in [PROPOSE, ACCEPT, REJECT, SET_SEVEN, RESET]:
        assert_true(not packet.semantics.node_for_id(action).enabled)
        var event = Event(SemanticActionEvent(action, ACTION_PRESS))
        assert_equal(panel.dispatch(event, packet.semantics), IDLE)
    app.dispatch_visible(REOPEN, packet.semantics)
    assert_equal(app.diagnostic, UNAVAILABLE)
    app.path = path
    app.dispatch_visible(RESET, packet.semantics)
    # A returned file alone cannot resume this session. Exercise the same
    # host entry point used by headless peers, without the panel's guard.
    assert_true(not app.complete(delayed))
    assert_true(not app.reply(turn, answer(turn.revision)))
    app.dispatch(PROPOSE)
    assert_true(not app.pending)
    app.dispatch(RESET)
    assert_equal(Journal(path).head(), 2)
    assert_true(app.offline and not app.pending)
    assert_equal(app.diagnostic, UNAVAILABLE)
    app.dispatch_visible(REOPEN, packet.semantics)
    assert_true(not app.offline)
    assert_equal(app.decide(old, True), STALE)
    assert_equal(app.left.to_json(), "[1,2,7,4,5]")
    assert_true(not app.complete(delayed))
    assert_true(app.complete(app.reducer.result()))
    print("PASS offline host refuses edits and delayed work until verified reopen")


def crossed_sessions(dir: String) raises:
    var a = Scratchpad(dir + "/a.db")
    var b = Scratchpad(dir + "/b.db")
    var request_a = a.proposer.start(1, a.left.to_json())
    var request_b = b.proposer.start(1, b.left.to_json())
    assert_true(not b.reply(request_a, answer(1)))
    assert_true(not b.pending)
    assert_true(b.reply(request_b, answer(1)))
    b.dispatch(REJECT)
    b.dispatch(RESET)
    a.dispatch(SET_SEVEN)
    assert_equal(a.revision, b.revision)
    a.dispatch(PROPOSE)
    # Point the open UI at a different workspace with an identical head.
    refuse_replaced_file(a.path, b.path)
    a.path = b.path
    with assert_raises():
        a.dispatch(ACCEPT)
    assert_equal(Journal(b.path).head(), 2)
    b.reopen()
    assert_equal(b.left.to_json(), "[1,2,3,4,5]")
    a.path = dir + "/vanished.db"
    with assert_raises():
        a.reopen()


def main() raises:
    var args = argv()
    var dir = args[1]
    if len(args) > 2:
        if args[2] == "fork":
            diverged_history(dir)
            return
        if args[2] == "prepare":
            var pad = Scratchpad(dir + "/approved.db")
            pad.dispatch(SET_SEVEN)
            assert_equal(pad.revision, 2)
            return
        if args[2] == "approve":
            var pad = Scratchpad(dir + "/approved.db")
            pad.dispatch(PROPOSE)
            with open(dir + "/request", "w") as dest:
                dest.write(String(pad.session, " ", pad.suggestion.command))
            pad.dispatch(ACCEPT)
            raise Error("fault injection did not terminate the process")
        if args[2] == "retry":
            var pad = Scratchpad(dir + "/approved.db")
            with open(dir + "/request", "r") as src:
                var ids = src.read()
                var parts = ids.split(" ")
                var original = Suggestion(2, Int(String(parts[0])))
                original.command = Int(String(parts[1]))
                assert_equal(pad.decide(original, True), DUPLICATE)
                original.revision = 3
                with assert_raises():
                    _ = pad.decide(original, True)
            assert_equal(pad.extra, "95")
            assert_equal(pad.left.to_json(), '[1,2,7,4,5,"sum of square"]')
            assert_equal(pad.left.to_json(), pad.right.to_json())
            assert_equal(Journal(pad.path).head(), 3)
            print("PASS process death after approval commit, retry and conflicting reuse")
            return
        var app = Scratchpad(dir + "/blocked.db")
        if args[2] == "blocked":
            app.dispatch(PROPOSE)
            app.dispatch(ACCEPT)
            assert_equal(app.diagnostic, RECOVERED)
            assert_equal(app.revision, 1)
            assert_equal(app.left.to_json(), "[1,2,3,4,5]")
            assert_true(not app.pending and not app.extra)
            assert_equal(app.left.to_json(), app.right.to_json())
            print("PASS failed SQLite write, reloaded committed state")
        return
    var recorded = EventReplay()
    recorded.append(Event(KeyEvent(KEY_TAB)))
    recorded.append(Event(KeyEvent(KEY_ENTER)))
    for action in [REJECT, PROPOSE, SET_SEVEN, ACCEPT, PROPOSE, ACCEPT, REOPEN, RESET]:
        recorded.append(Event(SemanticActionEvent(action, ACTION_PRESS)))
    var replay = event_replay_from_json(recorded.to_json())
    var a = exercise(dir + "/record.db", recorded)
    var b = exercise(dir + "/replay.db", replay)
    assert_equal(len(a), 10)
    for i in range(len(a)):
        assert_equal(a[i], b[i], String("replay divergence at step ", i))
    stale_receipt(dir + "/receipts.db")
    contended_workspace(dir + "/contention.db")
    unavailable_workspace(dir)
    crossed_sessions(dir)
    delayed_script(dir + "/script.db")
    stale_writer(dir + "/writers.db")
    refusal_and_retry(dir + "/retry.db")
    print("PASS two isolated replays, 10 semantic and pixel comparisons, approval and retry")
