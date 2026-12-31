"""Export committed Ink drawings into a new directory under a trusted parent."""

from std.os import mkdir
from moth import project_moth, read_moth
from replica import LEFT_WING, RIGHT_WING
from workspace import Workspace


@no_inline
def _write_and_reopen(path: String, drawing: String) raises:
    with open(path, "w") as output:
        output.write(drawing)
    with open(path, "r") as source:
        var stored = source.read()
        if stored != drawing:
            raise Error("Incomplete moth export")
        _ = read_moth(stored)


@no_inline
def export_moths(workspace: Workspace, svg: String, directory: String) raises:
    """Save a.svg and b.svg without syncing or accepting proposals.

    Requires exclusive use of the new directory. If writing or verification
    fails, leave the partial export for inspection and retry at a new path.
    """
    if not directory or "\x00" in directory:
        raise Error("Expected a new export directory")
    ref a = workspace.a.replica
    ref b = workspace.b.replica
    var first = project_moth(svg, a.color(LEFT_WING), a.color(RIGHT_WING))
    var second = project_moth(svg, b.color(LEFT_WING), b.color(RIGHT_WING))
    # Reserve the directory before opening either file. An existing directory
    # (even an empty one) or file must make this call fail.
    mkdir(directory)
    _write_and_reopen(directory + "/a.svg", first)
    _write_and_reopen(directory + "/b.svg", second)
