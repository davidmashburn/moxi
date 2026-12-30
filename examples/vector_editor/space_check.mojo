from std.testing import assert_equal, assert_true
import space_label as room
import recovery as log

def main() raises:
    assert_equal(room.journal_label(128*room.MIB, log.READY), "Journal 128 MiB left")
    assert_equal(room.journal_label(8*room.MIB, log.SAVING), "Journal 8 MiB left")
    assert_equal(room.journal_label(128*room.MIB-1, log.READY), "Journal 127.9 MiB left")
    assert_equal(room.journal_label(room.MIB-1, log.READY), "Journal 1023 KiB left")
    assert_equal(room.journal_label(1024, log.READY), "Journal 1 KiB left")
    assert_equal(room.journal_label(1, log.READY), "Journal <1 KiB left")
    assert_equal(room.journal_label(0, log.READY), "Journal full")
    assert_equal(room.journal_label(-1, log.READY), "Journal space unknown")
    assert_equal(room.journal_label(0, log.WAITING), "Journal loading…")
    assert_equal(room.journal_label(0, log.READ_ONLY), "Journal read-only")
    assert_equal(room.journal_label(0, log.FAILED), "Journal unavailable")
    assert_equal(room.journal_label(0, log.NO_SPACE), "Journal unavailable")
    assert_equal(room.journal_label(room.JOURNAL_LIMIT+1, log.READY), "Journal space unknown")
    assert_equal(room.journal_label(9223372036854775807, log.READY), "Journal space unknown")
    for hi in range(5):
        var height = 320 if hi == 0 else 375 if hi == 1 else 390 if hi == 2 else 768 if hi == 3 else 1024
        for ii in range(3):
            var inset = 0 if ii == 0 else 20 if ii == 1 else 34
            var upper = Float32(56)
            var bottom = Float32(height-inset-60)
            var panel = room.file_layout(upper, bottom)
            assert_true(panel.top >= upper+8)
            assert_true(panel.top+panel.height <= bottom+52+0.001)
            assert_true(panel.row > 0 and panel.row <= 44)
            assert_true(panel.top+8+4*(panel.row+panel.gap)+panel.row <= panel.top+panel.height)
    print("space label: 14 format/status and 15 layout cases passed")
