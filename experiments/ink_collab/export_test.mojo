"""Run from the repository root with a new, disposable test path."""

from std.os import mkdir, listdir
from std.os.path import exists
from std.sys import argv
from std.testing import assert_equal, assert_true, assert_false, assert_raises

from ymo.binary import bytes_equal
from moxi_vector.studio import plain_svg
from export_moths import export_moths
from moth import read_moth, project_moth
from replica import DEFAULT_RGB
from workspace import Workspace, A_LEFT, B_RIGHT, LINK, SUGGEST, PIN, FIRST_PIN, TEAL, IRIS, CORAL


def _read(path: String) raises -> String:
    with open(path, "r") as source:
        return source.read()


@no_inline
def _verify(path: String, baseline: String, left: Int, right: Int) raises -> String:
    var saved = _read(path)
    var doc = read_moth(saved)
    assert_equal(doc.studio.path_paint(0).color, UInt32((left << 8) | 255))
    assert_equal(doc.studio.path_paint(1).color, UInt32((right << 8) | 255))
    # Exact plain SVG including whitespace rules out any extra data.
    assert_equal(saved, plain_svg(doc.studio, doc.width, doc.height))
    # Repaint the reopened, editable curves. Canonical geometry and every
    # other fill must match the original fixture after restoring the gold.
    assert_equal(project_moth(saved, DEFAULT_RGB, DEFAULT_RGB), baseline)
    return saved^


@no_inline
def _reject(app: Workspace, svg: String, destination: String) raises:
    with assert_raises():
        export_moths(app, svg, destination)


def main() raises:
    var args = argv()
    if len(args) != 2:
        raise Error("Pass a new disposable test path")
    var root = args[1]
    mkdir(root)
    var svg = _read("examples/vector_editor/fixtures/moth.svg")
    var original = read_moth(svg)
    var baseline = plain_svg(original.studio, original.width, original.height)
    var app = Workspace()
    app.dispatch(A_LEFT, 0, 0)
    app.dispatch(B_RIGHT, 0, 0)
    app.dispatch(SUGGEST, 0, 0)
    var request = app.a.pending
    assert_true(request > 0 and app.a.suggested == CORAL)
    var a = app.a.replica.update()
    var b = app.b.replica.update()
    var offline = root + "/Offline pair"
    export_moths(app, svg, offline)
    assert_equal(len(listdir(offline)), 2)
    var first = _verify(offline + "/a.svg", baseline, TEAL, DEFAULT_RGB)
    var second = _verify(offline + "/b.svg", baseline, DEFAULT_RGB, IRIS)
    assert_true(first != second)
    assert_true(bytes_equal(a, app.a.replica.update()))
    assert_true(bytes_equal(b, app.b.replica.update()))
    assert_false(app.connected)
    assert_equal(app.a.pending, request)

    app.dispatch(LINK, request, 0)
    var synced = root + "/synced"
    export_moths(app, svg, synced)
    assert_equal(len(listdir(synced)), 2)
    var merged = _verify(synced + "/a.svg", baseline, TEAL, IRIS)
    assert_equal(merged, _verify(synced + "/b.svg", baseline, TEAL, IRIS))
    assert_equal(app.a.pending, request)

    a = app.a.replica.update()
    b = app.b.replica.update()
    app.dispatch(PIN, request, 1, 0)
    app.dispatch(FIRST_PIN, request, 1, 1)
    assert_true(app.preview and app.a.pending > request)
    var preview = root + "/private preview"
    export_moths(app, svg, preview)
    assert_equal(_read(preview + "/a.svg"), merged)
    assert_equal(_read(preview + "/b.svg"), merged)
    assert_true(bytes_equal(a, app.a.replica.update()))
    assert_true(bytes_equal(b, app.b.replica.update()))

    _reject(app, svg, offline)
    assert_equal(first, _read(offline + "/a.svg"))
    assert_equal(second, _read(offline + "/b.svg"))
    _reject(app, svg, synced + "/a.svg")
    assert_equal(merged, _read(synced + "/a.svg"))
    mkdir(root + "/empty")
    _reject(app, svg, root + "/empty")
    assert_equal(len(listdir(root + "/empty")), 0)
    _reject(app, svg, root + "/missing/child")
    _reject(app, svg, "")
    _reject(app, svg, root + "/bad\x00name")
    _reject(app, "<svg>", root + "/bad")
    assert_false(exists(root + "/bad"))
    assert_equal(len(listdir(root)), 4)
    print("Export passed. Offline bytes", first.byte_length(), second.byte_length(),
          "Synced bytes each", merged.byte_length())
