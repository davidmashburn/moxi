"""Bounded JSON adapter for the original nodes/links data shape."""
from std.collections import List
from moxi.json import json_read_string, json_is_control, json_document_is_valid, json_char, json_skip_whitespace, json_parse_value
from layout import Layout

struct Reader:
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
            raise Error(String("Expected ", expected, " at character ", self.pos))
        self.pos += 1
    def string(mut self) raises -> String:
        _ = self.peek()
        var result = json_read_string(self.text, self.pos)
        for glyph in result.codepoints():
            if json_is_control(String(glyph)):
                raise Error("Control characters are not supported in graph labels")
        return result

    def scalar(mut self) raises -> String:
        if self.peek() == chr(34):
            return self.string()
        var start = self.pos
        if not json_parse_value(self.text, self.pos):
            raise Error("Invalid scalar")
        var value = String(self.text[codepoint=start:self.pos])
        if value == "null" or value == "true" or value == "false" or value.startswith("[") or value.startswith("{"):
            raise Error("Node IDs and groups must be strings or numbers")
        return value
    def skip(mut self) raises:
        _ = self.peek()
        if not json_parse_value(self.text, self.pos):
            raise Error("Invalid JSON value")

struct PendingLink(ImplicitlyCopyable):
    var source: String
    var target: String
    var weight: Float64
    def __init__(out self, source: String, target: String, weight: Float64):
        self.source = source
        self.target = target
        self.weight = weight

def parse_graph(text: String) raises -> Layout:
    if text.count_codepoints() > 262144:
        raise Error("Graph JSON exceeds 256K characters")
    if not json_document_is_valid(text):
        raise Error("Invalid JSON document")
    var reader = Reader(text)
    var graph = Layout()
    var pending = List[PendingLink]()
    var groups = List[String]()
    var saw_nodes = False
    var saw_links = False
    reader.take("{")
    while reader.peek() != "}":
        var field = reader.string()
        reader.take(":")
        if field == "nodes":
            if saw_nodes:
                raise Error("Duplicate nodes member")
            saw_nodes = True
            reader.take("[")
            while reader.peek() != "]":
                reader.take("{")
                var id = String("")
                var group = String("0")
                var has_id = False
                var has_group = False
                while reader.peek() != "}":
                    var key = reader.string()
                    reader.take(":")
                    if key == "id":
                        if has_id:
                            raise Error("Duplicate id member")
                        id = reader.scalar()
                        has_id = True
                    elif key == "group":
                        if has_group:
                            raise Error("Duplicate group member")
                        group = reader.scalar()
                        has_group = True
                    else:
                        reader.skip()
                    if reader.peek() == "}":
                        break
                    reader.take(",")
                reader.take("}")
                if not has_id:
                    raise Error("Node is missing id")
                var group_index = -1
                for i in range(len(groups)):
                    if groups[i] == group:
                        group_index = i
                if group_index < 0:
                    group_index = len(groups)
                    groups.append(group)
                graph.add_node(id, group_index)
                if reader.peek() == "]":
                    break
                reader.take(",")
            reader.take("]")
        elif field == "links":
            if saw_links:
                raise Error("Duplicate links member")
            saw_links = True
            reader.take("[")
            while reader.peek() != "]":
                reader.take("{")
                var source = String("")
                var target = String("")
                var weight: Float64 = 1
                var has_source = False
                var has_target = False
                var has_value = False
                while reader.peek() != "}":
                    var key = reader.string()
                    reader.take(":")
                    if key == "source":
                        if has_source:
                            raise Error("Duplicate source member")
                        source = reader.scalar()
                        has_source = True
                    elif key == "target":
                        if has_target:
                            raise Error("Duplicate target member")
                        target = reader.scalar()
                        has_target = True
                    elif key == "value":
                        if has_value:
                            raise Error("Duplicate value member")
                        if reader.peek() == chr(34):
                            raise Error("Link value must be a number")
                        weight = Float64(reader.scalar())
                        has_value = True
                    else:
                        reader.skip()
                    if reader.peek() == "}":
                        break
                    reader.take(",")
                reader.take("}")
                if not has_source or not has_target:
                    raise Error("Link is missing source or target")
                if len(pending) >= 1024:
                    raise Error("This first version supports at most 1024 links")
                pending.append(PendingLink(source, target, weight))
                if reader.peek() == "]":
                    break
                reader.take(",")
            reader.take("]")
        else:
            reader.skip()
        if reader.peek() == "}":
            break
        reader.take(",")
    reader.take("}")
    if not saw_nodes or not saw_links:
        raise Error("Graph requires nodes and links arrays")
    for edge in pending:
        graph.add_link(edge.source, edge.target, edge.weight)
    return graph^

def load_graph(path: String) raises -> Layout:
    with open(path, "r") as file:
        var text = file.read(1048577)
        if text.byte_length() > 1048576:
            raise Error("Graph file exceeds 1 MiB")
        return parse_graph(text)
