"""Local, versioned FDG view snapshots, separate from original graph JSON.

Version 1 is an ordered JSON array: version, node identities/groups, links,
node dynamics keyed by identity, solver state, and view state. Floating point
values use signed IEEE Float64 bits for exact continuation; camera Float32s
are widened exactly. Transient pointer capture and composition are not saved.
Parsing constructs an independent app before a caller replaces an open graph.
"""
from std.collections import List
from std.math import isfinite
from std.memory import bitcast
from moxi import Point
from moxi.json import json_document_is_valid, json_quote
from moxi.controls_text import TextInputState
from graph_io import Reader
from graph_app import GraphApp, GraphTools
from layout import Layout

comptime VIEW_SNAPSHOT_VERSION = 1
comptime VIEW_SNAPSHOT_MAX_BYTES = 1048576


def _bits(value: Float64) -> String:
    return String(Int(bitcast[DType.int64](value)))


def _bool(value: Bool) -> String:
    return "true" if value else "false"


def _integer(mut reader: Reader) raises -> Int:
    if reader.peek() == chr(34):
        raise Error("Snapshot integer must be a JSON number")
    return Int(reader.scalar())


def _float(mut reader: Reader) raises -> Float64:
    var value = bitcast[DType.float64](Int64(_integer(reader)))
    if not isfinite(value):
        raise Error("Snapshot contains a non-finite number")
    return value


def _boolean(mut reader: Reader) raises -> Bool:
    if reader.peek() == "t":
        reader.take("t")
        reader.take("r")
        reader.take("u")
        reader.take("e")
        return True
    reader.take("f")
    reader.take("a")
    reader.take("l")
    reader.take("s")
    reader.take("e")
    return False


def view_snapshot_json(app: GraphApp) raises -> String:
    """Produce a self-contained local snapshot without advancing the solver."""
    if app.selected < -1 or app.selected >= len(app.graph.nodes):
        raise Error("Snapshot selection is outside the graph")
    var text = String("[", VIEW_SNAPSHOT_VERSION, ",[")
    for i in range(len(app.graph.nodes)):
        if i:
            text += ","
        var node = app.graph.nodes[i]
        text += String("[", json_quote(node.id), ",", node.group, "]")
    text += "],["
    for i in range(len(app.graph.links)):
        if i:
            text += ","
        var edge = app.graph.links[i]
        text += String("[", json_quote(app.graph.nodes[edge.source].id), ",", json_quote(app.graph.nodes[edge.target].id), ",", _bits(edge.weight), "]")
    text += "],["
    for i in range(len(app.graph.nodes)):
        if i:
            text += ","
        var node = app.graph.nodes[i]
        text += String("[", json_quote(node.id), ",", _bits(node.x), ",", _bits(node.y), ",", _bits(node.vx), ",", _bits(node.vy), ",", _bool(node.pinned), "]")
    text += String("],[", _bits(app.graph.alpha), ",", _bits(app.graph.charge), ",", _bits(app.graph.distance), ",", _bool(app.graph.paused), "],[", _bits(Float64(app.zoom)), ",", _bits(Float64(app.pan.x)), ",", _bits(Float64(app.pan.y)), ",")
    text += "null" if app.selected < 0 else json_quote(app.graph.nodes[app.selected].id)
    text += String(",", _bool(app.labels), ",", _bool(app.neighbors_only), ",", json_quote(app.query.text), ",", app.tools.value, ",", app.query.cursor, ",", app.query.anchor, ",", json_quote(app.message), "]]")
    # The same bounded parser rejects invalid in-memory state before emission.
    _ = parse_view_snapshot(text)
    return text


def parse_view_snapshot(text: String) raises -> GraphApp:
    """Validate every reference and build privately, with no live mutation."""
    if text.byte_length() > VIEW_SNAPSHOT_MAX_BYTES or not json_document_is_valid(text):
        raise Error("Invalid or oversized view snapshot")
    var reader = Reader(text)
    reader.take("[")
    if _integer(reader) != VIEW_SNAPSHOT_VERSION:
        raise Error("Unknown view snapshot version")
    reader.take(",")
    var graph = Layout()
    reader.take("[")
    while reader.peek() != "]":
        reader.take("[")
        var id = reader.string()
        reader.take(",")
        var group = _integer(reader)
        reader.take("]")
        graph.add_node(id, group)
        if reader.peek() == "]":
            break
        reader.take(",")
    reader.take("]")
    reader.take(",")
    reader.take("[")
    while reader.peek() != "]":
        reader.take("[")
        var source = reader.string()
        reader.take(",")
        var target = reader.string()
        reader.take(",")
        var weight = _float(reader)
        reader.take("]")
        graph.add_link(source, target, weight)
        if reader.peek() == "]":
            break
        reader.take(",")
    reader.take("]")
    reader.take(",")
    var seen = List[Bool]()
    for _ in range(len(graph.nodes)):
        seen.append(False)
    reader.take("[")
    var count = 0
    while reader.peek() != "]":
        reader.take("[")
        var index = graph.find(reader.string())
        if index < 0:
            raise Error("Snapshot state refers to a missing node ID")
        if seen[index]:
            raise Error("Duplicate snapshot node state")
        seen[index] = True
        count += 1
        reader.take(",")
        graph.nodes[index].x = _float(reader)
        reader.take(",")
        graph.nodes[index].y = _float(reader)
        reader.take(",")
        graph.nodes[index].vx = _float(reader)
        reader.take(",")
        graph.nodes[index].vy = _float(reader)
        reader.take(",")
        graph.nodes[index].pinned = _boolean(reader)
        reader.take("]")
        if reader.peek() == "]":
            break
        reader.take(",")
    reader.take("]")
    if count != len(graph.nodes):
        raise Error("Snapshot is missing node ID state")
    reader.take(",")
    reader.take("[")
    graph.alpha = _float(reader)
    reader.take(",")
    graph.charge = _float(reader)
    reader.take(",")
    graph.distance = _float(reader)
    reader.take(",")
    graph.paused = _boolean(reader)
    if graph.alpha < 0 or graph.alpha > 1 or graph.charge < 1 or graph.charge > 2000 or graph.distance <= 0:
        raise Error("Invalid snapshot solver parameters")
    reader.take("]")
    reader.take(",")
    reader.take("[")
    var app = GraphApp(graph^)
    app.zoom = Float32(_float(reader))
    reader.take(",")
    var x = Float32(_float(reader))
    reader.take(",")
    var y = Float32(_float(reader))
    if not isfinite(x) or not isfinite(y) or not isfinite(app.zoom) or app.zoom < 0.05 or app.zoom > 8:
        raise Error("Invalid snapshot camera")
    app.pan = Point(x, y)
    reader.take(",")
    if reader.peek() == "n":
        reader.take("n")
        reader.take("u")
        reader.take("l")
        reader.take("l")
    else:
        var selected = app.graph.find(reader.string())
        if selected < 0:
            raise Error("Snapshot selection refers to a missing node ID")
        app.select(selected)
    reader.take(",")
    app.labels = _boolean(reader)
    reader.take(",")
    app.neighbors_only = _boolean(reader)
    reader.take(",")
    app.query = TextInputState(reader.string())
    reader.take(",")
    var tools = _integer(reader)
    if tools < GraphTools.OVERVIEW.value or tools > GraphTools.ALL.value:
        raise Error("Unknown snapshot tools mode")
    app.tools = GraphTools(tools)
    reader.take(",")
    app.query.cursor = _integer(reader)
    reader.take(",")
    app.query.anchor = _integer(reader)
    var length = app.query.text.count_codepoints()
    if app.query.cursor < 0 or app.query.cursor > length or app.query.anchor < -1 or app.query.anchor > length:
        raise Error("Invalid snapshot query selection")
    reader.take(",")
    app.message = reader.string()
    reader.take("]")
    reader.take("]")
    if reader.peek() != "":
        raise Error("Trailing snapshot data")
    return app^


def restore_view_snapshot(mut app: GraphApp, text: String) raises:
    """Commit only after the complete snapshot passes validation."""
    var replacement = parse_view_snapshot(text)
    app = replacement^


def load_view_snapshot(path: String) raises -> GraphApp:
    with open(path, "r") as file:
        var text = file.read(VIEW_SNAPSHOT_MAX_BYTES + 1)
        return parse_view_snapshot(text)
