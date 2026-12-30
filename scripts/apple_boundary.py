#!/usr/bin/env python3
"""Check application sources, build recipes and Clang compilation records."""
import argparse
import csv
import json
import re
import shlex
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OBJC = {".m", ".mm", ".M", ".mi", ".mii"}
SOURCE = OBJC | {".c", ".C", ".cc", ".cpp", ".cxx", ".c++", ".h", ".hh", ".hpp", ".inc", ".def",
                 ".inl", ".swift", ".mojo", ".metal"}
RECIPE = {".sh", ".bash", ".py", ".cmake", ".toml", ".mk", ".xcconfig", ".pbxproj",
          ".mjs", ".cjs", ".js", ".ninja", ".rsp", ".in", ".patch", ".diff", ".template"}
APPLE_MODULE = (r"(?:Cocoa|AppKit|UIKit|SwiftUI|(?:Core)?Foundation|CoreGraphics|CoreText|"
                r"Metal(?:Kit)?|Quartz(?:Core)?|SceneKit|UniformTypeIdentifiers|"
                r"ApplicationServices|objc)")
APPLE_API = re.compile(r"(?:#\s*(?:import|include)\s*[<\"]" + APPLE_MODULE
                       + r"(?:/|[>\"])|(?:@import|\bimport)\s+(?:(?:class|struct|enum|protocol|func|var|typealias)\s+)?" + APPLE_MODULE
                       + r"\b|^\s*from\s+" + APPLE_MODULE + r"\s+import\b|@(?:implementation|interface)\s+\w+|\bobjc_(?:msgSend|getClass)\b)", re.M)
INCLUDE = re.compile(r'#\s*(?:include|import)\s*[<"]([^">]+)[">]')
INPUT = re.compile(r"""[\w.*/${}+-]+\.(?:m|mm|M|mi|mii)(?=["'\s;)\],]|$)""")
FORCED_LANGUAGE = re.compile(r"""(?:-x[\s"',=]*objective-c(?:\+\+)?|-ObjC(?:\+\+)?(?=\s|$)|\bLANGUAGE[\s=]+OBJC(?:XX)?\b|\bsourcecode\.cpp?\.objcpp\b|\bsourcecode\.c\.objc\b)""", re.I)


def known_files(root):
    result = subprocess.check_output(
        ["git", "ls-files", "-co", "--exclude-standard", "-z"], cwd=root)
    return sorted({p for raw in result.split(b"\0") if raw
                   for p in [Path(raw.decode())] if (root / p).is_file()})


def read_ledger(path):
    with path.open() as stream:
        rows = list(csv.DictReader(stream, delimiter="\t"))
    entries = {Path(row["path"]): row for row in rows}
    if len(entries) != len(rows) or any(not all(row.values()) for row in rows):
        raise ValueError(f"incomplete or repeated ledger row in {path}")
    valid = {"backend", "backend-test", "data"}
    for path, row in entries.items():
        if row["owner"] not in valid:
            raise ValueError(f"{path}: unknown Apple source owner {row['owner']}")
        if path.is_absolute() or ".." in path.parts:
            raise ValueError(f"{path}: source paths must be relative to the repository")
        if row["owner"] == "backend-test" and path.parts[:2] != ("native", "tests") and path.parts[0] != "tests":
            raise ValueError(f"{path}: Apple test support belongs in native/tests or tests")
        if row["owner"] == "data" and path.suffix != ".mm":
            raise ValueError(f"{path}: only Freeplane maps may use the data exception")
        if row["owner"] == "backend" and path.parts[0] != "native":
            raise ValueError(f"{path}: app-local files cannot be Apple backends")
    return entries


def read_recipe_edges(path):
    with path.open() as stream:
        rows = csv.DictReader(stream, delimiter="\t")
        return {(row["recipe"], token) for row in rows for token in row["inputs"].split(" | ")}


def is_backend_reference(token, backend):
    # A recipe may link an identified backend translation unit directly.
    # Stripping only a leading checkout variable keeps app-local lookalikes visible.
    path = re.sub(r'^\$(?:\{(?:root|repo|moxi_dir)\}|(?:root|repo|moxi_dir))/', '', token)
    return Path(path) in backend


def scan(root, paths, owners):
    findings = {}
    edges = set()
    backend = {p for p, row in owners.items() if row["owner"] == "backend"}
    apple_headers = {(root / p).resolve() for p in owners if p.suffix in {".h", ".inc", ".def"}}
    for path in paths:
        if path == Path("tests/test_apple_boundary.py") or path == Path("scripts/apple_boundary.py"):
            continue
        source = path.suffix in SOURCE
        recipe = path.suffix in RECIPE or path.name in {"Makefile", "CMakeLists.txt"}
        if not source and not recipe:
            continue
        content = (root / path).read_text(errors="replace")
        if owners.get(path, {}).get("owner") == "data":
            try:
                is_map = ET.fromstring(content).tag == "map"
            except ET.ParseError:
                is_map = False
            if not is_map:
                findings[path] = "expected a Freeplane XML document"
            continue
        issue = None
        if path.suffix in OBJC or (recipe and set(path.suffixes[:-1]) & OBJC):
            issue = "Objective-C or Objective-C++ source"
        elif APPLE_API.search(content):
            issue = "Apple UI import or Objective-C declaration"
        if source and not issue:
            for token in INCLUDE.findall(content):
                included = (root / path.parent / token).resolve()
                if Path(token).suffix in OBJC or included in apple_headers:
                    issue = f"includes Apple implementation {token}"
                    break
        if issue:
            findings[path] = issue
        if recipe:
            for match in FORCED_LANGUAGE.finditer(content):
                # Xcode's file type belongs to its referenced input, not the whole target.
                if path.suffix == ".pbxproj" and match.group().startswith("sourcecode."):
                    line = content[content.rfind("\n", 0, match.start()) + 1:content.find("\n", match.end())]
                    name = re.search(r'\bpath = "?([^";]+)', line)
                    token = f"{match.group()} {name.group(1) if name else '(unspecified)'}"
                else:
                    token = match.group()
                edges.add((str(path), token))
            for match in INPUT.finditer(content):
                token = match.group()
                if (path.suffix == ".py" and token == "re.M" and
                        content[match.start()-1:match.start()] not in {"'", '"'}):
                    continue  # Python's regular-expression flag.
                if not is_backend_reference(token, backend):
                    edges.add((str(path), token))
    return findings, edges


def expand_responses(args, cwd, active=()):
    for arg in args:
        if not arg.startswith("@"):
            yield arg
            continue
        response = (cwd / arg[1:]).resolve()
        if response in active:
            raise ValueError(f"cyclic compiler response file: {response}")
        yield from expand_responses(shlex.split(response.read_text()), cwd, (*active, response))


def clang_records(directory):
    # Multi-input compile-and-link commands can append several records to a
    # single Clang fragment, each followed by a comma.
    records = []
    for path in sorted(directory.glob("*.json")):
        fragment = path.read_text().strip().removesuffix(",")
        records.extend(json.loads("[" + fragment + "]"))
    return records


MOJO_IMPORT = re.compile(r"^\s*from[ \t]+([.\w]+)[ \t]+import[ \t]+(\([^)]*\)|[^\n#]+)"
                         r"|^\s*import[ \t]+([^\n#]+)", re.M)


def mojo_modules(content):
    for module, members, imports in MOJO_IMPORT.findall(content):
        if module:
            yield module
        for clause in (members or imports).strip("()").split(","):
            name = clause.strip().split(" as ")[0].strip()
            if re.fullmatch(r"[.\w]+", name):
                base = module.rstrip(".")
                yield (base + "." if base else module) + name


def mojo_inputs(record):
    cwd = Path(record["directory"])
    args = list(expand_responses(record["arguments"], cwd))
    directories = []
    pending = []
    for index, arg in enumerate(args):
        if arg == "-I" and index + 1 < len(args):
            directories.append(cwd / args[index + 1])
        elif arg.startswith("-I") and len(arg) > 2:
            directories.append(cwd / arg[2:])
        elif arg.endswith(".mojo"):
            pending.append((cwd / arg).resolve())
    if "precompile" in args:
        for arg in args:
            package = cwd / arg / "__init__.mojo"
            if package.is_file():
                pending.append(package.resolve())
    seen = set()
    while pending:
        path = pending.pop()
        if path in seen:
            continue
        seen.add(path)
        content = path.read_text(errors="replace")
        yield path, content
        for name in mojo_modules(content):
            dots = len(name) - len(name.lstrip("."))
            bases = [path.parents[dots - 1]] if dots else [path.parent, *directories]
            parts = name.lstrip(".").split(".")
            for base in bases:
                module = base.joinpath(*parts)
                options = [Path(str(module) + ".mojo"), module / "__init__.mojo"]
                target = next((p for p in options if p.is_file()), None)
                if target:
                    pending.append(target.resolve())
                    for depth in range(1, len(parts)):
                        init = base.joinpath(*parts[:depth], "__init__.mojo")
                        if init.is_file():
                            pending.append(init.resolve())
                    break


def compiled_issues(records, backend):
    """Inspect actual inputs. Only implementation units owned by the backend may use Apple UI."""
    issues = []
    for record in records:
        cwd = Path(record["directory"])
        unit = (cwd / record["file"]).resolve()
        if unit in backend:
            continue
        args = list(expand_responses(record["arguments"], cwd))
        if FORCED_LANGUAGE.search(" ".join(args)) or unit.suffix in OBJC:
            issues.append(f"{unit}: compiled as Objective-C in the application target")
            continue
        # Include both explicit compiler imports and the app's local header graph.
        include_dirs = []
        pending = [unit]
        args = iter(args)
        for arg in args:
            if arg in {"-I", "-iquote", "-isystem"}:
                include_dirs.append(cwd / next(args))
            elif arg.startswith("-I") and len(arg) > 2:
                include_dirs.append(cwd / arg[2:])
            elif arg in {"-include", "-imacros"}:
                pending.append((cwd / next(args)).resolve())
        seen = set()
        while pending:
            path = pending.pop()
            if path in seen:
                continue
            seen.add(path)
            if path in backend or path.suffix in OBJC:
                issues.append(f"{unit}: includes Apple backend implementation {path}")
                continue
            contents = path.read_text(errors="replace")
            if APPLE_API.search(contents):
                issues.append(f"{unit}: Apple UI or Objective-C declaration in {path}")
            for name in INCLUDE.findall(contents):
                if Path(name).suffix in OBJC:
                    issues.append(f"{unit}: includes Objective-C implementation {name}")
                    continue
                for directory in (path.parent, *include_dirs):
                    candidate = directory / name
                    if candidate.is_file():
                        pending.append(candidate.resolve())
                        break
    return issues


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--require-mojo", action="store_true", help="require a traced Mojo application build")
    parser.add_argument("--clang-fragments", type=Path,
                        help="directory of actual -gen-cdb-fragment-path output for a migrated target")
    args = parser.parse_args()
    root = args.root.resolve()
    owners = read_ledger(root / "docs/apple-boundary-sources.tsv")
    errors = []
    if args.clang_fragments:
        records = clang_records(args.clang_fragments)
        if not records:
            errors.append(f"{args.clang_fragments}: no Clang compilation records")
        allowed = {(root / p).resolve() for p, row in owners.items() if row["owner"] == "backend"}
        errors.extend(compiled_issues(records, allowed))
        mojo_log = args.clang_fragments / "mojo.jsonl"
        mojo_commands = [json.loads(line) for line in mojo_log.read_text().splitlines()] if mojo_log.exists() else []
        if args.require_mojo and not any("build" in r["arguments"] and any(a.endswith(".mojo") for a in r["arguments"])
                                          for r in mojo_commands):
            errors.append("no Mojo application compilation recorded")
        sources = set()
        for command in mojo_commands:
            for path, content in mojo_inputs(command):
                if path not in sources and APPLE_API.search(content):
                    errors.append(f"{path}: Apple API in a Mojo application input")
                sources.add(path)
        summary = f"{len(records)} Clang records, {len(sources)} local Mojo source files"
    else:
        expected = read_recipe_edges(root / "docs/apple-boundary-build-inputs.tsv")
        findings, edges = scan(root, known_files(root), owners)
        errors = [f"{p}: {detail}" for p, detail in findings.items()
                  if p not in owners or owners[p]["owner"] == "data"]
        stale = {p for p, row in owners.items() if p not in findings and
                 (row["owner"] != "data" or not (root / p).is_file())}
        errors += [f"{p}: remove obsolete source exception" for p in sorted(stale)]
        errors += [f"{p}: unreviewed Apple build input {s}" for p, s in sorted(edges - expected)]
        errors += [f"{p}: remove obsolete build input {s}" for p, s in sorted(expected - edges)]
        summary = f"{len(edges)} recorded build inputs"
    for error in errors:
        print(error, file=sys.stderr)
    if errors:
        return 1
    print(f"Apple boundary passed ({len(owners)} classified files, {summary})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
