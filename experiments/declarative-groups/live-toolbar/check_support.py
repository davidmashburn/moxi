"""Synthetic fixture edits for the repeatable production-host checks."""
from pathlib import Path

INITIAL = '''toolbar(
    button("Apply draft", key="primary", action="apply", shortcut="cmd+s"),
    button("Revert draft", key="secondary", action="revert", shortcut="cmd+r"),
    button("Increment draft", key="increment", action="increment", shortcut="cmd+k"),
)
'''
RENAMED = '''toolbar(
    button("Undo local edits", key="secondary", action="revert", shortcut="cmd+r"),
    button("Save current value", key="primary", action="apply", shortcut="cmd+s"),
    button("Add one", key="increment", action="increment", shortcut="cmd+k"),
)
'''
FIXTURES = {
    "initial": INITIAL,
    "rename-reorder": RENAMED,
    "shortcut-edit": RENAMED.replace('cmd+r', 'pending').replace('cmd+s', 'cmd+r').replace('pending', 'cmd+s'),
    "replacement": RENAMED.replace('"primary", action="apply"', '"primary", action="revert"').replace('"Save current value"', '"Discard current edits"'),
    "invalid": 'toolbar(button("Incomplete edit", key="primary", action=',
    "invalid-shortcut": INITIAL.replace('shortcut="cmd+r"', 'shortcut="cmd+s"'),
}


def write_fixture(path: str, name: str) -> None:
    destination = Path(path)
    temporary = destination.with_suffix(".pending")
    temporary.write_text(FIXTURES[name])
    temporary.replace(destination)


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("name", choices=FIXTURES)
    parser.add_argument("path", type=Path)
    args = parser.parse_args()
    write_fixture(str(args.path), args.name)
