"""Versioned fixed controls and stable targets, never serialized live components."""
from moxi import local_files
from moxi.json import json_read_string, json_is_control, json_quote, json_char, json_document_is_valid, json_skip_whitespace, json_parse_number
from model import Investigation, MembershipMode, ModelKind, FixtureState, FIXTURE_ID, TARGET_ID, PANEL_CONTROLS

comptime PANEL_VERSION = 1
comptime RULE_ID = "reading>=70"
comptime MAX_PANEL_BYTES = 8192


struct Reader:
    """Small strict reader; escape decoding follows the existing FDG adapter."""
    var text: String
    var pos: Int

    def __init__(out self, text: String):
        self.text = text
        self.pos = 0

    def peek(mut self) -> String:
        self.pos = json_skip_whitespace(self.text, self.pos)
        return json_char(self.text, self.pos)

    def take(mut self, expected: String) raises:
        if self.peek() != expected:
            raise Error("Invalid panel value type")
        self.pos += 1

    def string(mut self) raises -> String:
        _ = self.peek()
        var result = json_read_string(self.text, self.pos)
        for glyph in result.codepoints():
            if json_is_control(String(glyph)):
                raise Error("Panel text cannot contain control characters")
        return result

    def number_text(mut self) raises -> String:
        _ = self.peek()
        var start = self.pos
        if not json_parse_number(self.text, self.pos):
            raise Error("Expected a panel number")
        return String(self.text[codepoint=start:self.pos])


def panel_json(model: Investigation) raises -> String:
    model.validate_panel()
    return String('{"version":', PANEL_VERSION, ',"fixture":', json_quote(FIXTURE_ID),
        ',"target":', json_quote(TARGET_ID), ',"fixture_state":', json_quote(model.fixture.value),
        ',"cohort_name":', json_quote(model.name), ',"hypothesis":', json_quote(model.hypothesis),
        ',"membership":', json_quote(model.mode.value), ',"rule":', json_quote(RULE_ID),
        ',"members":', model.ids(), ',"model":', json_quote(model.fit.kind.value),
        ',"coefficients":[', model.fit.c0, ',', model.fit.c1, ',', model.fit.c2,
        '],"controls":', PANEL_CONTROLS, '}')


def parse_panel(text: String) raises -> Investigation:
    if text.byte_length() > MAX_PANEL_BYTES or not json_document_is_valid(text):
        raise Error("Invalid panel JSON or file exceeds 8 KiB")
    var reader = Reader(text)
    var model = Investigation()
    var seen = List[String]()
    reader.take("{")
    while reader.peek() != "}":
        var key = reader.string()
        for field in seen:
            if field == key:
                raise Error("Duplicate panel field")
        seen.append(key)
        reader.take(":")
        if key == "version":
            if Int(reader.number_text()) != PANEL_VERSION:
                raise Error("Unsupported panel version")
        elif key == "fixture":
            if reader.string() != FIXTURE_ID:
                raise Error("Unknown fixture; refusing to retarget observations")
        elif key == "target":
            if reader.string() != TARGET_ID:
                raise Error("Unknown panel target")
        elif key == "fixture_state":
            model.fixture = FixtureState.parse(reader.string())
        elif key == "cohort_name":
            model.name = reader.string()
        elif key == "hypothesis":
            model.hypothesis = reader.string()
        elif key == "membership":
            model.mode = MembershipMode.parse(reader.string())
        elif key == "rule":
            if reader.string() != RULE_ID:
                raise Error("Unsupported cohort rule")
        elif key == "members":
            reader.take("[")
            while reader.peek() != "]":
                model.members.append(Int(reader.number_text()))
                if len(model.members) > 8:
                    raise Error("Too many cohort members")
                if reader.peek() == "]":
                    break
                reader.take(",")
            reader.take("]")
        elif key == "model":
            model.fit.kind = ModelKind.parse(reader.string())
        elif key == "coefficients":
            reader.take("[")
            model.fit.c0 = Float64(reader.number_text())
            reader.take(",")
            model.fit.c1 = Float64(reader.number_text())
            reader.take(",")
            model.fit.c2 = Float64(reader.number_text())
            reader.take("]")
        elif key == "controls":
            reader.take("[")
            if reader.string() != "refit":
                raise Error("Unsupported panel controls")
            reader.take(",")
            if reader.string() != "coefficients":
                raise Error("Unsupported panel controls")
            reader.take("]")
        else:
            raise Error("Unsupported panel field")
        if reader.peek() == "}":
            break
        reader.take(",")
    reader.take("}")
    if len(seen) != 12:
        raise Error("Panel is missing required fields")
    # Set the declared fixture without re-collecting or overwriting frozen IDs.
    model.notebook.rows[1].reading = 76 if model.fixture == FixtureState.CROSSING else 58
    model.fitted = True
    model.validate_panel()
    return model^


def save_panel(path: String, model: Investigation) raises:
    var contents = panel_json(model)
    var filename = path
    if local_files.write_atomic(filename, contents) == 0:
        raise Error("Could not save panel; previous file was preserved")


def load_panel(path: String) raises -> Investigation:
    with open(path, "r") as source:
        return parse_panel(source.read(MAX_PANEL_BYTES + 1))
