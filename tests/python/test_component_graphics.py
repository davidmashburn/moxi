from dataclasses import FrozenInstanceError
from unittest.mock import patch
from uuid import UUID

import pytest

from moxi import PlotSpec
from moxi.component import ColumnView, Node, NodeKind, PlotSnapshot, Point, Rect
from moxi.drawing import Color, CommandKind, Scene
from moxi._native_graphics import ColumnKind, plot_payload


def test_native_drawing_values_and_node_contract():
    scene = Scene().rect(Rect(0, 0, 20, 10), Color(1, 0, 0))
    scene.circle(Point(20, 20), 5, Color(0, 1, 0))
    scene.line(Point(0, 0), Point(10, 10), Color(0, 0, 1), 2)
    scene.text("native", Rect(2, 3, 40, 20), font_size=18)
    assert [command.kind for command in scene.commands] == [
        CommandKind.RECT, CommandKind.ROUNDED_RECT, CommandKind.LINE, CommandKind.TEXT]
    assert all(isinstance(command.kind, CommandKind) for command in scene.commands)
    # Independent wire values are shared with Mojo's existing Scene contract.
    assert [command.kind.value for command in scene.commands] == [1, 2, 3, 4]
    assert scene.commands[1].bounds == Rect(15, 15, 10, 10)
    view = ColumnView(Rect(0, 0, 300, 300))
    view.add_canvas(1, scene)
    assert view.nodes[0].kind is NodeKind.CANVAS
    assert view.nodes[0].scene is scene
    with pytest.raises(TypeError):
        view.add(Node(2, NodeKind.CANVAS))
    with pytest.raises(ValueError):
        Scene().line(Point(0, 0), Point(1, 1), Color(0, 0, 0), 0)
    with pytest.raises(ValueError):
        Scene().rect(Rect(0, 0, float("nan"), 1), Color(0, 0, 0))
    with pytest.raises(ValueError):
        Scene().rect(Rect(0, 0, 1, 1), Color(2, 0, 0))


def test_typed_plot_payload_preserves_nullable_named_columns():
    spec = PlotSpec("typed")
    spec.add_line(x_field="time", y_field="reading")
    node = Node(1, NodeKind.PLOT, plot=spec, data={
        "time": [10, 20, 30], "reading": [1.5, None, float("inf")],
        "enabled": [True, False, None], "group": ["a", None, "b"],
        "x": [0, float("nan"), 2],
    })
    _, columns, rows, _ = plot_payload(node)
    fields = {name: (kind, cells) for name, kind, cells in columns}
    assert rows == 3
    assert fields["time"][0] is ColumnKind.INT64
    assert fields["reading"] == (ColumnKind.FLOAT64, ((True, 1.5), (False, 0.0), (False, 0.0)))
    assert fields["enabled"][0] is ColumnKind.BOOL
    assert fields["group"][0] is ColumnKind.STRING
    assert fields["x"][1][1] == (False, 0.0)
    assert fields["y"][1] == ((False, 0.0),) * 3


def test_snapshot_is_owned_and_reused_without_reconversion():
    spec = PlotSpec("prepared")
    spec.add_scatter()
    data = {"x": [1, 2], "y": [3, 4]}
    snapshot = PlotSnapshot(spec, data)
    view = ColumnView(Rect(0, 0, 300, 300))
    view.add_plot(1, snapshot)
    node = view.nodes[0]
    original = plot_payload(node)
    assert UUID(original[3].split(":", 1)[1]).version == 4
    data["y"][0] = 99
    spec.title = "changed"
    with patch("moxi._native_graphics._prepare_plot", side_effect=AssertionError("reconverted")):
        assert plot_payload(node) is original
        assert plot_payload(node) is original
    assert 'prepared' in original[0] and 'changed' not in original[0]
    assert original[1][1][2][0] == (True, 3.0)
    with pytest.raises(FrozenInstanceError):
        snapshot.title = "mutable"
    with pytest.raises(TypeError):
        original[1][1][2][0] = (True, 99)
    assert PlotSnapshot(spec, data)._payload[3] != original[3]


def test_mutable_inputs_reflect_edits_and_invalid_data_is_explicit():
    spec = PlotSpec()
    spec.add_line()
    data = {"x": [1], "y": [2]}
    node = Node(1, NodeKind.PLOT, plot=spec, data=data)
    before = plot_payload(node)
    data["y"][0] = 3
    assert plot_payload(node)[3] != before[3]
    for bad in ({"x": ["category"], "y": [1]},
                {"x": [1e100], "y": [1]},
                {"x": [1], "y": [1], "n": [2**64]},
                {"x": [1], "y": [1], "mixed": [object()]}):
        with pytest.raises((TypeError, ValueError)):
            plot_payload(Node(2, NodeKind.PLOT, plot=spec, data=bad))
