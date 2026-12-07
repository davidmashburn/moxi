"""Lower a saved card layout to the component's three typed slot functions."""
import argparse
import json
from enum import Enum
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "data"))
from compile_view import Node, Tag, parse


class Slot(Enum):
    TOOLBAR = "toolbar"
    DETAIL = "detail"
    EMPTY = "empty"


# Actions remain typed at the Mojo boundary; command availability is per card.
ACTIONS = {
    "save": ("save", "Bool(card.draft)"), "revert": ("revert", "Bool(card.draft)"),
    "close": ("close", "Bool(card.draft)"), "open": ("open_draft", "not card.draft"),
}
DEFAULT = {
    Slot.TOOLBAR: [Node(Tag.BUTTON, {"text": "Save", "action": "save"}, [])],
    Slot.DETAIL: [Node(Tag.EDITOR, {"label": "Draft"}, [])],
    Slot.EMPTY: [Node(Tag.TEXT, {"value": "No draft"}, [])],
}


def quote(value):
    return json.dumps(value, ensure_ascii=False)


def emit(node, slot, lines, indent="    ", index=0):
    if node.tag == Tag.TEXT:
        line = f'ui.label({quote(node.attrs["value"])})'
    elif node.tag == Tag.EDITOR and slot == Slot.DETAIL:
        line = f'ui.text_input({quote(node.attrs["label"])}, card.draft.value().text, Card.edit)'
    elif node.tag == Tag.BUTTON and node.attrs["action"] in ACTIONS:
        method, enabled = ACTIONS[node.attrs["action"]]
        line = f'ui.button({quote(node.attrs["text"])}, Card.{method}, enabled={enabled})'
    elif node.tag == Tag.WHEN and node.attrs["test"] in {"dirty", "occupied"}:
        predicate = "card.dirty(document)" if node.attrs["test"] == "dirty" else "card.draft"
        lines.extend([indent + f"if {predicate}:", indent + f'    ui.begin_scope("when_{index}")'])
        emit(node.children[0], slot, lines, indent + "    ")
        lines.append(indent + "    ui.end_scope()")
        return
    else:
        raise ValueError(f"unsupported {node.tag.value} in {slot.value}: {node.attrs}")
    lines.append(indent + line)


def compile_card(root):
    if root.tag != Tag.CARD:
        raise ValueError("expected card")
    overrides = {}
    for node in root.children:
        if node.tag != Tag.SLOT:
            raise ValueError("card children must be named slots")
        slot = Slot(node.attrs["name"])
        if slot in overrides:
            raise ValueError(f"duplicate slot {slot.value}")
        overrides[slot] = node.children
    lines = ["from card import Card", "from moxi.authoring import UI",
             "from moxi_demo.authoring_examples.shared import Document", ""]
    for slot in Slot:
        lines.append(f"def {slot.value}(mut ui: UI[Card, Document], card: Card, document: Document):")
        children = overrides.get(slot, DEFAULT[slot])
        for i, child in enumerate(children):
            emit(child, slot, lines, index=i)
        if not children:
            lines.append("    pass")
        lines.append("")
    return "\n".join(lines)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    try:
        args.output.write_text(compile_card(parse(args.source)))
    except (SyntaxError, ValueError) as exc:
        parser.exit(1, f"{args.source}: {exc}\n")
