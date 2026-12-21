"""The launcher supplies an empty, temporary database path for this replay."""

from std.sys import argv
from trace import replay


def main() raises:
    var args = argv()
    replay(args[1], args[2])
