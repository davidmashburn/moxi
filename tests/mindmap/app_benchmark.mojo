from std.time import perf_counter_ns
from std.collections import List
from moxi import Rect, Event
from moxi.event import FRAME_TICK_KIND
from moxi_mindmap.fixtures import large_map
from moxi_mindmap.application import MindMapApp
from moxi_mindmap.commands import MapCommand

def percentiles(kind: String, mut times: List[Float64], published: List[Int]):
    var low = published[0]
    var high = low
    for count in published:
        low = min(low, count)
        high = max(high, count)
    for i in range(len(times)):
        for j in range(i + 1, len(times)):
            if times[j] < times[i]:
                var old = times[i]
                times[i] = times[j]
                times[j] = old
    print(kind, "samples", len(times), "p95_ms", times[19], "p99_max_ms", times[20],
          "min_published", low, "max_published", high)

def main() raises:
    for count in [100, 1000, 10000]:
        for folded in [False, True]:
            var start = perf_counter_ns()
            var app = MindMapApp(large_map(count, folded))
            var constructed = perf_counter_ns()
            var candidate = app.doc
            candidate.topics[len(candidate.topics)-1].text += " revised"
            _ = app.commit(candidate, "Benchmark update")
            var updated = perf_counter_ns()
            var commands = app.app.paint().count()
            var painted = perf_counter_ns()
            print("app_topics", count, "folded", folded, "construct_ms", Float64(constructed-start)/1e6,
                  "semantic_update_ms", Float64(updated-constructed)/1e6, "paint_list_ms", Float64(painted-updated)/1e6,
                  "ordinary_commands", commands, "viewport", 1180, 820, "published_topics", len(app.app.component.publication.visible))
    # Measure demand without culling. Only the linked native adapter can
    # establish whether both the paint and accessibility publications fit.
    var capacity = MindMapApp(large_map(1000), Rect(0,0,100000,100000))
    var ordinary = capacity.app.paint().count()
    var published = len(capacity.app.component.publication.visible)
    if published != 1000:
        raise Error("capacity fixture must publish all 1,000 topics")
    print("capacity_probe_ordinary_commands", ordinary, "published_topics", published,
          "semantic_nodes", len(capacity.app.accessibility().nodes), "native_submission", "NOT_MEASURED")
    var local = MindMapApp(large_map(1000))
    var edit_times = List[Float64]()
    var move_times = List[Float64]()
    var reflow_times = List[Float64]()
    var edit_counts = List[Int]()
    var move_counts = List[Int]()
    var reflow_counts = List[Int]()
    for trial in range(21):
        local.select(1000)
        var start = perf_counter_ns()
        local.expected = local.history.generation
        var candidate = local.doc
        candidate.topics[len(candidate.topics)-1].text = String("Edit ", trial, " 日本語")
        _ = local.commit(candidate, "Edit timing")
        _ = local.app.paint()
        edit_times.append(Float64(perf_counter_ns()-start)/1e6)
        edit_counts.append(len(local.app.component.publication.visible))
        start = perf_counter_ns()
        local.begin_move()
        local.close_search()
        local.propose(2 if trial % 2 == 0 else 3, 0)
        local.finish_move()
        _ = local.app.paint()
        move_times.append(Float64(perf_counter_ns()-start)/1e6)
        move_counts.append(len(local.app.component.publication.visible))
        var tick = Event()
        tick.kind = FRAME_TICK_KIND
        tick.delta_seconds = 0.09
        start = perf_counter_ns()
        _ = local.dispatch(tick)
        _ = local.app.paint()
        reflow_times.append(Float64(perf_counter_ns()-start)/1e6)
        reflow_counts.append(len(local.app.component.publication.visible))
    print("application_topics", 1000, "viewport", 1180, 820)
    percentiles("1000-topic_application_edit", edit_times, edit_counts)
    percentiles("1000-topic_application_move_preview_commit", move_times, move_counts)
    percentiles("1000-topic_application_reflow_frame", reflow_times, reflow_counts)
    print("No allocator or GPU/presentation measurements. Fixture matrix uses one sample; 1000-topic edit/move use 21 samples. Not native frame acceptance.")
