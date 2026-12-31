from std.testing import assert_equal, assert_true
from moxi.json import json_read_string, json_quote
from moxi_plot.plot_spec_json import _read_string


def main() raises:
    var text = String('x"\\u03b1\\ud83c\\udf10\\/"!')
    var pos = 1
    assert_equal(json_read_string(text, pos), "α🌐/")
    assert_equal(pos, text.count_codepoints() - 1)
    var parsed = _read_string(text, 1)
    assert_true(parsed.ok)
    assert_equal(parsed.value, "α🌐/")
    assert_equal(parsed.next, pos)
    var controls = String("")
    for i in range(32):
        controls += chr(i)
    controls += chr(34)
    controls += chr(92)
    pos = 0
    assert_equal(json_read_string(json_quote(controls), pos), controls)
    for bad in ['"\\ud800"', '"\\udc00"', '"\\ud800\\u0041"', '"\\u01"', '"\\x"', '"']:
        pos = 0
        var rejected = False
        try:
            _ = json_read_string(String(bad), pos)
        except:
            rejected = True
        assert_true(rejected)
        assert_equal(pos, 0)
        assert_true(not _read_string(String(bad), 0).ok)
