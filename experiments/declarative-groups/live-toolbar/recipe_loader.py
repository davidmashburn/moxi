"""Bounded live call-data reader. The recipe is parsed, never executed."""
import ast
from dataclasses import dataclass
from enum import Enum
import hashlib
from pathlib import Path


class Action(str, Enum):
    APPLY = "apply"
    REVERT = "revert"
    INCREMENT = "increment"


class Shortcut(str, Enum):
    SAVE = "cmd+s"
    REVERT = "cmd+r"
    INCREMENT = "cmd+k"


@dataclass(frozen=True)
class Command:
    key: str
    text: str
    action: Action
    shortcut: Shortcut


def parse(source: str) -> list[Command]:
    """toolbar(button(text, key=..., action=..., shortcut=...), ...)."""
    if len(source.encode("utf-8")) > 16_384:
        raise ValueError("recipe exceeds 16 KiB")
    root = ast.parse(source, mode="eval").body
    if not (isinstance(root, ast.Call) and isinstance(root.func, ast.Name)
            and root.func.id == "toolbar" and not root.keywords):
        raise ValueError("expected toolbar(button(...), ...)")
    if not 1 <= len(root.args) <= 6:
        raise ValueError("toolbar requires one to six buttons")
    commands: list[Command] = []
    for node in root.args:
        if not (isinstance(node, ast.Call) and isinstance(node.func, ast.Name)
                and node.func.id == "button" and len(node.args) == 1):
            raise ValueError("toolbar children must be button(text, key=..., action=..., shortcut=...)")
        attrs: dict[str, str] = {}
        for keyword in node.keywords:
            if keyword.arg not in {"key", "action", "shortcut"} or keyword.arg in attrs:
                raise ValueError("button has an unknown, repeated, or unpacked attribute")
            if not isinstance(keyword.value, ast.Constant) or not isinstance(keyword.value.value, str):
                raise ValueError("button attributes must be literal strings")
            attrs[keyword.arg] = keyword.value.value
        if set(attrs) != {"key", "action", "shortcut"}:
            raise ValueError("button requires key, action, and shortcut")
        if not isinstance(node.args[0], ast.Constant) or not isinstance(node.args[0].value, str):
            raise ValueError("button text must be a literal string")
        text = node.args[0].value
        if not text or not text.isprintable() or len(text) > 42:
            raise ValueError("button text requires 1–42 printable characters")
        key = attrs["key"]
        if not key or len(key) > 32 or not all(c.isascii() and (c.isalnum() or c in "_-") for c in key):
            raise ValueError("button key requires 1–32 ASCII letters, digits, underscores, or hyphens")
        command = Command(key, text, Action(attrs["action"]), Shortcut(attrs["shortcut"]))
        if any(other.key == key for other in commands):
            raise ValueError(f"duplicate button key: {key}")
        if any(other.shortcut is command.shortcut for other in commands):
            raise ValueError(f"duplicate shortcut: {command.shortcut.value}")
        commands.append(command)
    return commands


def inspect(path: str) -> dict:
    """One read supplies both the fingerprint and the complete candidate."""
    try:
        with Path(path).open("rb") as handle:
            raw = handle.read(16_385)
        fingerprint = hashlib.sha256(raw).hexdigest()
        source = raw.decode("utf-8")
        commands = parse(source)
    except (OSError, UnicodeError, ValueError, SyntaxError, RecursionError) as exc:
        fingerprint = locals().get("fingerprint", "read-error:" + str(exc))
        # Keep native diagnostics short enough to remain visible in the panel.
        return {"fingerprint": fingerprint, "error": str(exc)[:150], "commands": []}
    return {"fingerprint": fingerprint, "error": "", "commands": [
        {"key": c.key, "text": c.text, "action": c.action.value, "shortcut": c.shortcut.value}
        for c in commands
    ]}
