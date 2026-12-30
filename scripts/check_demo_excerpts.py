"""Check that each source panel quotes its lesson, allowing explicit omissions."""

import json
from pathlib import Path
import re
from textwrap import indent

CATALOG = Path("src/moxi_demo/demo_entry.mojo")
ENTRY = re.compile(
    r'^ +("[^"\n]+\.mojo"),\n +("[^"\n]+"),\n +\w+,\n +(?:True|False),\n +(".*"),$',
    re.MULTILINE,
)


def matches_excerpt(source, excerpt):
    """Allow one common dedent. Every block must match whole lines in order."""
    parts = excerpt.split("\n# …\n")
    if not all(part.strip() for part in parts):
        return False
    lines = "\n" + source + "\n"
    first = parts[0].splitlines()[0]
    for match in re.finditer(r"^( *)" + re.escape(first) + "$", source, re.MULTILINE):
        offset = 0
        for part in parts:
            block = "\n" + indent(part, match[1]) + "\n"
            start = lines.find(block, offset)
            if start < 0:
                break
            offset = start + len(block) - 1
        else:
            return True
    return False


def main():
    catalog = CATALOG.read_text()
    entries = ENTRY.findall(catalog)
    if not entries or len(entries) != catalog.count("self.entries.append(DemoEntry("):
        raise SystemExit("Unrecognized DemoEntry layout. Check the catalog parser.")
    manifest = Path("pixi.toml").read_text()
    for entry in entries:
        source, task, excerpt = map(json.loads, entry)
        if not re.search(rf"^{re.escape(task)}\s*=", manifest, re.MULTILINE):
            raise SystemExit(f"Missing catalog task: {task}")
        if not matches_excerpt(Path(source).read_text(), excerpt):
            raise SystemExit(f"{task}: stale source excerpt. Copy lines from {source}, "
                             "using a standalone '# …' between blocks.")
    print(f"Verified {len(entries)} catalog tasks and source excerpts.")


if __name__ == "__main__":
    main()
