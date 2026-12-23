"""Checked export regression; build with workbench_export_write_host.c."""

from std.ffi import external_call
from std.os import listdir, stat
from std.tempfile import TemporaryDirectory
from moxi.testing import test_check
from moxi_demo.workbench_files import write_workbench_export

comptime NO_FAULT = 0
comptime OPEN_FAILURE = 1
comptime SHORT_THEN_EIO = 2
comptime TRANSIENT_SHORT = 3
comptime ZERO_PROGRESS = 4


def _read(path: String) raises -> String:
    with open(path, "r") as source:
        return source.read()


def _check_fault(root: String, suffix: String, fault: Int) raises -> Bool:
    var path = root + suffix
    var old = "previous bytes\n"
    # The first seven bytes split the rocket's UTF-8 encoding.
    var payload = "x,λ,🚀,value\n1,2,3,4\n"
    write_workbench_export(path, old)
    var before_count = len(listdir(root))
    external_call["moxi_export_test_arm", NoneType](path.as_c_string_span().ptr(), Int32(fault))
    var caught = False
    try:
        write_workbench_export(path, payload)
    except:
        caught = True
    var hit = external_call["moxi_export_test_hit", Int32]()
    var closed = external_call["moxi_export_test_closed", Int32]()
    external_call["moxi_export_test_arm", NoneType](path.as_c_string_span().ptr(), Int32(NO_FAULT))
    var valid = hit == 1 and closed == 1 and len(listdir(root)) == before_count
    if fault == TRANSIENT_SHORT:
        valid = valid and not caught and Int(stat(path).st_size) == payload.byte_length() and _read(path) == payload
    else:
        valid = valid and caught
    if fault == OPEN_FAILURE:
        valid = valid and _read(path) == old
    print("EXPORT", suffix, fault, "caught", caught, "closed", closed, "PASS", valid)
    # No rollback is promised after truncation; a fresh request must work.
    write_workbench_export(path, payload)
    test_check(_read(path) == payload)
    return valid


def main() raises:
    with TemporaryDirectory() as root:
        var valid = True
        for target in range(2):
            var suffix = "/selected.csv" if target == 0 else "/scatter.svg"
            for fault in range(OPEN_FAILURE, ZERO_PROGRESS + 1):
                var result = _check_fault(root, suffix, fault)
                valid = result and valid
        var empty = root + "/empty.csv"
        write_workbench_export(empty, "old")
        write_workbench_export(empty, "")
        test_check(_read(empty) == "")
        test_check(valid)
        print("PASS checked export writes, descriptor cleanup, UTF-8 and retries")
