"""Run filesystem checks without hiding failures during directory cleanup."""

from std.collections import Optional
from std.tempfile import TemporaryDirectory


def check_in_temporary_directory(check: def(String) raises thin -> None) raises:
    # The locked Mojo runtime suppresses errors escaping TemporaryDirectory.
    var failure = Optional[Error]()
    with TemporaryDirectory() as root:
        try:
            check(root)
        except error:
            failure = error^
    if failure:
        raise failure.take()
