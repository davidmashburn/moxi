"""Strict, bounded adapter for the editable SVG trial; not a general SVG importer.

No URI resolution or external reads. Inkscape helpers use only task-owned local
synthetic files in automatically removed temporary directories.
"""
from __future__ import annotations

import math
import re
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

SVG = "http://www.w3.org/2000/svg"
INK = "https://moxi.graphics/ns/editable-ink/1"
SODIPODI = "http://sodipodi.sourceforge.net/DTD/sodipodi-0.dtd"
REAL_INKSCAPE = "http://www.inkscape.org/namespaces/inkscape"
MAX_DOCUMENT = 8 * 1024 * 1024
MAX_METADATA = 256 * 1024
MAX_PATH = 2 * 1024 * 1024
MAX_NODES = 10000
MAX_MARKS = 2048
PATH_ORDER = ("fill", "stroke", "stroke-width", "stroke-linecap", "stroke-linejoin", "opacity", "d")


def _require(condition, message):
    if not condition:
        raise ValueError(message)


def _plain_attributes(element, allowed):
    _require(set(element.attrib) <= set(allowed), f"Unsupported attributes on {element.tag}")


def _blank(text):
    return not text or not text.strip()


def project_document(source: str | bytes) -> list[dict]:
    """Return bounded projections only after the complete document is accepted.

    Attribute ordering and editor-generated ids are ignored. All rendering
    attribute values must survive exactly. Even equivalent rewrites can reject.
    """
    raw = source.encode("utf-8") if isinstance(source, str) else source
    _require(len(raw) <= MAX_DOCUMENT, "Document byte cap")
    _require(b"\0" not in raw, "Only UTF-8 XML supported")
    raw.decode("utf-8", errors="strict")
    declaration = re.match(br'^\s*<\?xml\s+([^?]*)\?>', raw)
    if declaration:
        declared = re.search(br'encoding\s*=\s*[\"\']([^\"\']+)', declaration[1], re.I)
        _require(declared is None or declared[1].lower() in {b"utf-8", b"utf8"}, "Only UTF-8 XML supported")
    # Disable DTD/entity expansion and processing instructions such as stylesheets.
    _require(not re.search(br"<!\s*(DOCTYPE|ENTITY)\b", raw, re.I), "DTD/entity unsupported")
    without_decl = re.sub(br"^\s*<\?xml\s+[^?]*\?>", b"", raw, count=1)
    _require(b"<?" not in without_decl, "Processing instructions unsupported")
    parser = ET.XMLPullParser(events=("start", "end"))
    root = None
    depth = nodes = 0
    for offset in range(0, len(raw), 4096):
        parser.feed(raw[offset:offset + 4096])
        for event, element in parser.read_events():
            if event == "start":
                depth += 1
                nodes += 1
                _require(depth <= 8 and nodes <= MAX_NODES, "XML structural cap")
                if root is None:
                    root = element
            else:
                depth -= 1
    parser.close()
    _require(root is not None and root.tag == f"{{{SVG}}}svg", "SVG root required")
    for attr in root.attrib:
        _require(attr in {"width", "height", "viewBox", "version", "id"}
                 or attr in {f"{{{SODIPODI}}}docname", f"{{{REAL_INKSCAPE}}}version"},
                 "Unsupported root style, transform or attribute")
    _require(_blank(root.text), "Unexpected SVG text")
    values = [float(v) for v in root.attrib.get("viewBox", "").replace(",", " ").split()]
    _require(len(values) == 4 and values[0] == 0 and values[1] == 0
             and all(math.isfinite(v) for v in values)
             and 0 < values[2] <= 1e12 and 0 < values[3] <= 1e12, "Unsupported viewBox")
    records = []
    ids = set()
    for group in root:
        _require(_blank(group.tail), "Unexpected SVG tail")
        if group.tag == f"{{{SVG}}}defs":
            _require(len(group) == 0 and _blank(group.text), "Rendering definitions unsupported")
            _plain_attributes(group, {"id"})
            continue
        if group.tag == f"{{{SODIPODI}}}namedview":
            # Only known nonrendering editor state, never arbitrary event/URI attrs.
            _require(len(group) == 0, "Unsupported editor state descendants")
            harmless = {"id", "pagecolor", "bordercolor", "borderopacity", "showborder", "showgrid"}
            harmless.update(f"{{{REAL_INKSCAPE}}}{name}" for name in (
                "showpageshadow", "pageopacity", "pagecheckerboard", "deskcolor",
                "zoom", "cx", "cy", "window-width", "window-height", "window-x",
                "window-y", "window-maximized", "current-layer", "document-units"))
            _plain_attributes(group, harmless)
            continue
        _require(group.tag == f"{{{SVG}}}g", "Only editable mark groups supported")
        _plain_attributes(group, {"id"})
        identifier = group.attrib.get("id", "")
        _require(re.fullmatch(r"moxi-ink-[0-9]+", identifier) is not None and identifier not in ids,
                 "Missing or duplicate mark id")
        ids.add(identifier)
        _require(len(records) < MAX_MARKS and len(group) == 2 and _blank(group.text), "Mark structural cap")
        metadata, path = group
        _require(metadata.tag == f"{{{SVG}}}metadata" and path.tag == f"{{{SVG}}}path",
                 "Mark requires metadata followed by one path")
        _require(_blank(metadata.tail) and _blank(path.tail), "Unexpected mark text")
        _plain_attributes(metadata, {"id"})
        _require(len(metadata) == 1 and _blank(metadata.text), "Single metadata record required")
        ink = metadata[0]
        _require(ink.tag == f"{{{INK}}}ink" and len(ink) == 0 and _blank(ink.tail),
                 "Unsupported metadata namespace or children")
        _require(set(ink.attrib) == {"version", "encoding", "checksum"}, "Unsupported metadata attributes")
        _require(ink.attrib["version"] == "1" and ink.attrib["encoding"] == "base64-f64-le",
                 "Unsupported metadata version or encoding")
        checksum = ink.attrib["checksum"]
        _require(re.fullmatch(r"[0-9a-f]{16}", checksum) is not None, "Invalid metadata checksum")
        payload = ink.text or ""
        _require(len(payload.encode("utf-8")) <= MAX_METADATA, "Metadata cap")
        _require(len(path) == 0 and _blank(path.text), "Path descendants unsupported")
        _plain_attributes(path, set(PATH_ORDER) | {"id"})
        _require("fill" in path.attrib and "d" in path.attrib, "Missing path attributes")
        _require(all('"' not in v and "&" not in v and "<" not in v for v in path.attrib.values()),
                 "Noncanonical path values")
        projection = "<path" + "".join(f' {k}="{path.attrib[k]}"' for k in PATH_ORDER if k in path.attrib) + "/>\n"
        _require(len(projection.encode("utf-8")) <= MAX_PATH, "Path byte cap")
        records.append({"payload": payload, "checksum": checksum, "fallback": projection,
                        "version": 1, "encoding": "base64-f64-le"})
    _require(records, "No supported editable marks")
    return records


def _run(source: Path, output: Path, actions=""):
    executable = shutil.which("inkscape")
    _require(executable is not None, "Installed Inkscape CLI required")
    command = [executable, str(source), "--export-type=svg", f"--export-filename={output}"]
    if actions:
        command.append(f"--actions={actions};export-do")
    completed = subprocess.run(command, capture_output=True, text=True, timeout=30)
    _require(completed.returncode == 0 and output.exists(), "Inkscape SVG serialization failed: " + completed.stderr[-500:])
    _require(output.stat().st_size <= MAX_DOCUMENT, "Inkscape output cap")


def inkscape_roundtrip(source: str) -> list[dict]:
    with tempfile.TemporaryDirectory(prefix="moxi-editable-") as directory:
        folder = Path(directory)
        before, after = folder / "before.svg", folder / "after.svg"
        before.write_text(source)
        _run(before, after)
        result = project_document(after.read_bytes())
        print(f"INKSCAPE open/serialize marks={len(result)} bytes={before.stat().st_size}->{after.stat().st_size}", flush=True)
        return result


def adapter_checks(source: str) -> int:
    """Mutations rejected before any author-point decoder can be called."""
    project_document(source)
    replacements = [
        ('<g id="moxi-ink-0"', '<g transform="translate(5 7)" id="moxi-ink-0"'),
        ('<g id="moxi-ink-0"', '<g opacity="0.5" id="moxi-ink-0"'),
        ('<path fill=', '<path style="fill:red" fill='),
        ('<path fill=', '<path transform="scale(2)" fill='),
        ('<svg ', '<svg style="opacity:0.5" '),
        ('<svg ', '<svg transform="translate(1 0)" '),
        ('version="1" encoding=', 'version="2" encoding='),
        (INK, INK + "/unknown"),
        ('<metadata>', '<metadata><foreign/>'),
        ('<path fill=', '<use href="https://example.invalid/external.svg"/><path fill='),
        ('<svg ', '<?xml-stylesheet href="https://example.invalid/x.css"?><svg '),
        ('<svg ', '<!DOCTYPE svg [<!ENTITY x "hello">]><svg '),
    ]
    for old, new in replacements:
        _require(old in source, "Mutation fixture missing")
        changed = source.replace(old, new, 1)
        try:
            project_document(changed)
        except (ValueError, ET.ParseError):
            pass
        else:
            raise AssertionError("Unsafe mutation accepted: " + new)
    # Plain SVG is intentionally outside the editable recovery subset.
    try:
        project_document(f'<svg xmlns="{SVG}" viewBox="0 0 2 2"><path d="M0 0L1 1"/></svg>')
    except ValueError:
        pass
    else:
        raise AssertionError("Plain SVG accepted as editable")
    # Real editor transform actions and style changes must also refuse recovery.
    with tempfile.TemporaryDirectory(prefix="moxi-editable-mutations-") as directory:
        folder = Path(directory)
        before = folder / "before.svg"
        before.write_text(source)
        for label, actions in [
            ("transform", "select-by-id:moxi-ink-0;object-set-attribute:transform,translate(5 7)"),
            ("style", "select-by-id:moxi-ink-0;object-set-attribute:style,opacity:0.5"),
        ]:
            output = folder / f"{label}.svg"
            _run(before, output, actions)
            _require(label.encode() in output.read_bytes(), "Editor mutation absent")
            try:
                project_document(output.read_bytes())
            except ValueError:
                pass
            else:
                raise AssertionError("Editor mutation accepted: " + label)
    print(f"PASS adapter rejected {len(replacements)+3} unsupported/XML/editor mutations", flush=True)
    return len(replacements) + 3


def raster_check(source: str, plain: str) -> int:
    """Independent same-scale render of metadata and ordinary fallback pages."""
    from PIL import Image, ImageChops
    with tempfile.TemporaryDirectory(prefix="moxi-editable-raster-") as directory:
        folder = Path(directory)
        saved_input, saved_output = folder / "save-input.svg", folder / "saved.svg"
        saved_input.write_text(source)
        _run(saved_input, saved_output)
        saved = saved_output.read_text()
        images = []
        for name, value in (("editable", source), ("plain", plain), ("saved", saved)):
            svg, png = folder / f"{name}.svg", folder / f"{name}.png"
            svg.write_text(value)
            completed = subprocess.run([shutil.which("inkscape"), str(svg), "--export-type=png",
                                        f"--export-filename={png}", "--export-width=512", "--export-height=512"],
                                       capture_output=True, timeout=30)
            _require(completed.returncode == 0 and png.exists(), "Raster export failed")
            images.append(Image.open(png).convert("RGBA"))
        changed = 0
        for image in images[1:]:
            diff = ImageChops.difference(images[0], image)
            changed += sum(any(pixel) for pixel in diff.getdata())
        _require(changed == 0, f"Metadata changed rendered pixels: {changed}")
        scratch = sum(p.stat().st_size for p in folder.iterdir())
        print(f"PASS independent 512x512 metadata/fallback raster changed_pixels={changed} scratch={scratch}", flush=True)
        return scratch


def edited_records(source: str) -> list[dict]:
    """Return syntactically valid but no-longer-matching saved records for core rejection."""
    cases = []
    with tempfile.TemporaryDirectory(prefix="moxi-editable-altered-") as directory:
        folder = Path(directory)
        for name in ("geometry", "paint", "opacity", "metadata"):
            root = ET.fromstring(source)
            group = list(root)[0]
            path = group[1]
            if name == "geometry":
                path.set("d", "M1 1L" + path.attrib["d"][1:])
            elif name == "paint":
                path.set("fill", "rgb(254,0,128)")
            elif name == "opacity":
                path.set("opacity", "0.25")
            else:
                ink = group[0][0]
                payload = ink.text
                first = next(i for i, char in enumerate(payload) if not char.isspace())
                ink.text = payload[:first] + ("A" if payload[first] != "A" else "B") + payload[first + 1:]
            before, after = folder / f"{name}-before.svg", folder / f"{name}-after.svg"
            before.write_bytes(ET.tostring(root))
            _run(before, after)
            cases.append(project_document(after.read_bytes())[0])
    print("INKSCAPE reserialized 4 externally altered geometry/paint/opacity/metadata fixtures", flush=True)
    return cases


def parser_bounds(source: str) -> int:
    failures = [
        b" " * (MAX_DOCUMENT + 1),
        ('<?xml version="1.0" encoding="UTF-16"?><!DOCTYPE svg [<!ENTITY x "x">]><svg>&x;</svg>').encode("utf-16"),
        ('<svg xmlns="' + SVG + '" viewBox="0 0 1 1">' + '<g>' * 9 + '</g>' * 9 + '</svg>').encode(),
        ('<svg xmlns="' + SVG + '" viewBox="0 0 1 1">' + '<defs/>' * (MAX_NODES + 1) + '</svg>').encode(),
        source.replace('checksum="', 'style="opacity:0" checksum="', 1).encode(),
    ]
    for candidate in failures:
        try:
            project_document(candidate)
        except (ValueError, UnicodeError, ET.ParseError):
            pass
        else:
            raise AssertionError("Parser bound/mutation accepted")
    print(f"PASS {len(failures)} document/encoding/depth/node/metadata-attribute caps", flush=True)
    return len(failures)
