"""Compile two data syntaxes to the same small set of typed Moxi constructors."""
import argparse
import ast
from dataclasses import dataclass
from enum import Enum
import json
from pathlib import Path
import xml.etree.ElementTree as ET


class Tag(Enum):
    DOCUMENT = "document"
    FRAGMENT = "fragment"
    USE = "use"
    SECTION = "section"
    LABEL = "label"
    BUTTON = "button"
    WHEN = "when"
    DRAFTS = "drafts"
    CARD = "card"
    SLOT = "slot"
    TEXT = "text"
    EDITOR = "editor"


# The first attribute may also be written as the first positional string.
ATTRS = {
    Tag.DOCUMENT: (), Tag.FRAGMENT: ("name",), Tag.USE: ("name",),
    Tag.SECTION: ("key",), Tag.LABEL: ("bind",), Tag.BUTTON: ("text", "action"),
    Tag.WHEN: ("test",), Tag.DRAFTS: ("include",),
    Tag.CARD: (), Tag.SLOT: ("name",), Tag.TEXT: ("value",), Tag.EDITOR: ("label",),
}
ACTIONS = {"revert_group", "reverse_drafts", "toggle_details", "toggle_filter", "pin_next"}


@dataclass
class Node:
    tag: Tag
    attrs: dict[str, str]
    children: list["Node"]

    def __post_init__(self):
        if set(self.attrs) != set(ATTRS[self.tag]):
            raise ValueError(f"{self.tag.value} requires attributes {ATTRS[self.tag]}")
        if any(not v or not v.isprintable() for v in self.attrs.values()):
            raise ValueError(f"{self.tag.value} requires nonempty printable attributes")
        if self.tag in (Tag.FRAGMENT, Tag.WHEN):
            if len(self.children) != 1:
                raise ValueError(f"{self.tag.value} requires one child")
        elif self.tag not in (Tag.DOCUMENT, Tag.SECTION, Tag.CARD, Tag.SLOT) and self.children:
            raise ValueError(f"{self.tag.value} cannot contain children")


def from_call(expr):
    if not isinstance(expr, ast.Call) or not isinstance(expr.func, ast.Name):
        raise ValueError(f"expected a node call at line {expr.lineno}")
    tag = Tag(expr.func.id)
    args = list(expr.args)
    attrs = {}
    if ATTRS[tag] and args and isinstance(args[0], ast.Constant) and isinstance(args[0].value, str):
        attrs[ATTRS[tag][0]] = args.pop(0).value
    for kw in expr.keywords:
        if kw.arg is None or kw.arg in attrs or not isinstance(kw.value, ast.Constant) or not isinstance(kw.value.value, str):
            raise ValueError(f"expected a unique literal attribute at line {kw.lineno}")
        attrs[kw.arg] = kw.value.value
    return Node(tag, attrs, [from_call(arg) for arg in args])


def from_xml(element):
    if (element.text or "").strip() or (element.tail or "").strip():
        raise ValueError("use a label binding or button text attribute for content")
    return Node(Tag(element.tag), element.attrib, [from_xml(child) for child in element])


def parse(source):
    if source.suffix == ".xml":
        return from_xml(ET.parse(source).getroot())
    if source.suffix == ".calls":
        return from_call(ast.parse(source.read_text(), mode="eval").body)
    raise ValueError("expected a .calls or .xml file")


def compile_view(root):
    if root.tag != Tag.DOCUMENT or not root.children or root.children[-1].tag != Tag.SECTION:
        raise ValueError("document must end in one root section")
    fragments = {}
    definitions = []

    def expression(node):
        attrs = node.attrs
        if node.tag == Tag.USE and attrs["name"] in fragments:
            return fragments[attrs["name"]]
        if node.tag == Tag.SECTION:
            args = [json.dumps(attrs["key"], ensure_ascii=False), *map(expression, node.children)]
            return f"Section({', '.join(args)})"
        if node.tag == Tag.LABEL and attrs["bind"] == "name":
            return "Label(group.name)"
        if node.tag == Tag.BUTTON and attrs["action"] in ACTIONS:
            text = json.dumps(attrs["text"], ensure_ascii=False)
            return f"Button({text}, on_click=Group.{attrs['action']})"
        if node.tag == Tag.WHEN and attrs["test"] == "expanded":
            return f"When(group.expanded, {expression(node.children[0])})"
        if node.tag == Tag.DRAFTS and attrs["include"] in {"visible_draft", "pinned_draft"}:
            return f"DraftRows(key=drafts_key, include=Group.{attrs['include']})"
        raise ValueError(f"unsupported {node.tag.value} or unresolved binding {attrs}")

    for node in root.children[:-1]:
        if node.tag != Tag.FRAGMENT or node.attrs["name"] in fragments:
            raise ValueError("expected unique fragment definitions before root")
        value = expression(node.children[0])
        symbol = f"fragment_{len(fragments)}"
        definitions.append(f"    var {symbol} = {value}\n")
        fragments[node.attrs["name"]] = symbol

    return (
        "from view_nodes import Button, DraftRows, Label, Section, When\n"
        "from trial import Group\nfrom moxi.authoring import UI\n"
        "from moxi_demo.authoring_examples.shared import Document\n\n"
        "def render_group(mut ui: UI[Group, Document], group: Group, document: Document, drafts_key: Int):\n"
        + "".join(definitions)
        + f"    var view = {expression(root.children[-1])}\n"
        "    view.emit(ui, group, document)\n"
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    try:
        args.output.write_text(compile_view(parse(args.source)))
    except (ValueError, SyntaxError, ET.ParseError) as exc:
        parser.exit(1, f"{args.source}: {exc}\n")
