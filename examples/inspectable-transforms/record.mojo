"""Decode the versioned world-coordinate command using Moxi's JSON grammar."""
from moxi.json import (json_char, json_fragment_is_valid, json_parse_string,
                       json_parse_value, json_skip_whitespace)
from std.math import isfinite


def identifier(token: String) -> String:
    # All protocol identifiers are ASCII. Accept equivalent escaped JSON spelling.
    var last = token.count_codepoints() - 1
    if last < 1 or json_char(token, 0) != '"':
        return ""
    var name = String()
    var i = 1
    while i < last:
        var ch = json_char(token, i)
        i += 1
        if ch == chr(92):
            ch = json_char(token, i)
            i += 1
            if ch == "u":
                var code = 0
                for _ in range(4):
                    var digit = ord(json_char(token, i).lower())
                    code = code * 16 + (digit - 48 if digit <= 57 else digit - 87)
                    i += 1
                if code > 127:
                    return ""
                ch = chr(code)
            elif ch != "/":
                return ""
        name += ch
    return name


def command_fields(text: String, operation: String, target: String) raises -> List[Int]:
    if not json_fragment_is_valid(text, object_only=True):
        raise Error("Expected a command object")
    var fields = Dict[String,String]()
    var pos = json_skip_whitespace(text, json_skip_whitespace(text, 0) + 1)
    while json_char(text, pos) != "}":
        var first = pos
        _ = json_parse_string(text, pos)
        var key = identifier(String(text[codepoint=first:pos]))
        first = json_skip_whitespace(text, json_skip_whitespace(text, pos) + 1)
        pos = first
        _ = json_parse_value(text, pos)
        fields[key] = String(text[codepoint=first:pos])
        pos = json_skip_whitespace(text, pos)
        if json_char(text, pos) == ",":
            pos = json_skip_whitespace(text, pos + 1)
    if identifier(fields["operation"]) != operation or identifier(fields["target"]) != target:
        raise Error("Command identity mismatch")
    var numbers = List[Int]()
    for key in ["version", "revision", "from", "to"]:
        # A quoted number, boolean, or nonintegral number is a wire type error.
        var token = fields[key]
        var ch = json_char(token, 0)
        if ch != "-" and (ord(ch) < 48 or ord(ch) > 57):
            raise Error("Expected a JSON number")
        var number = Float64(token)
        if not isfinite(number) or abs(number) > 9007199254740991 or Float64(Int(number)) != number:
            raise Error("Expected a safe integer")
        numbers.append(Int(number))
    if numbers[0] != 1 or numbers[1] < 0 or numbers[2] == numbers[3]:
        raise Error("Invalid command version, revision, or change")
    return numbers^
