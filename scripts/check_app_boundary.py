#!/usr/bin/env python3
"""Check both core package independence and platform access in portable code."""
import io
import re
import sys
import tokenize
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PORTABLE = ("examples", "src/moxi_demo", "src/moxi_vector", "src/moxi_fractal")
# Two existing C++ examples consume Moxi's shared C interfaces.
CPP = {"examples/foldable-motif/project.cpp"} | {
    f"examples/lived-spaces/{name}" for name in (
        "preview.hpp", "preview_check.cpp", "replay.hpp", "scene.hpp", "score.hpp", "window.cpp",
    )
}
NATIVE = {".c", ".cc", ".cpp", ".cxx", ".h", ".hpp", ".m", ".mm", ".swift",
          ".metal", ".java", ".kt", ".rs", ".dll", ".dylib", ".so", ".a"}
HOST = re.compile(r"moxi_(?:app|host|ios|macos|android|win32|window|replay)_\w+")
FORBIDDEN = re.compile(
    r"\b(?:ffi|external_call|DLHandle|CompilationTarget|UnsafePointer|MutUntrackedOrigin|ImmutUntrackedOrigin|"
    r"MacOS\w+|BACKEND_(?:LINUX|MACOS_APPKIT|WINDOWS|ANDROID|IOS|WEB)|MOXI_(?:WEB|PORTABLE|CANVAS)_HOST|"
    r"UIKit|AppKit|Cocoa|SwiftUI|Foundation|CoreGraphics|MetalKit|Win32|JNIEnv|"
    r"is_(?:macos|darwin|apple|ios|windows|linux|android)|target_os|os_is_\w+)\b"
    r"|\b(?:window|source|view)\s*\.\s*_?handle\b"
    r"|@\s*export\b|\babi\s*\("
    r"|\b(?:import|from)\s+(?:\w+\s*\.\s*)*(?:native|platform|syscall|darwin|macos|ios|android|win32|posix|linux|windows|apple_bundle|coretext|metal|native_instance|native_window|native_frame|native_clipboard)\b"
)


def source_issues(path, text, symbols):
    # Mojo shares Python's string and comment delimiters. Keep source line
    # numbers, but ignore documentation and user-facing mentions of SDKs.
    lines = {}
    try:
        for tok in tokenize.generate_tokens(io.StringIO(text).readline):
            row = tok.start[0]
            if tok.type == tokenize.STRING:
                value = tok.string[1:-1]
                if (HOST.fullmatch(value) or value in symbols or value == "NSApplicationIcon"
                        or value.startswith(("/System/Library/", "/Applications/", "/sdcard/", "/proc/"))):
                    yield f"{path}:{row}: use a portable service or semantic icon for {value}"
            elif tok.type in (tokenize.NAME, tokenize.OP):
                lines.setdefault(row, []).append(tok.string)
    except (IndentationError, tokenize.TokenError) as error:
        yield f"{path}: cannot check source: {error}"
    for row, parts in lines.items():
        code = " ".join(parts)
        if FORBIDDEN.search(code) or HOST.search(code):
            yield f"{path}:{row}: keep platform and ABI access behind Moxi"


def core_issues(path, text):
    # A sibling dependency would break installations of the standalone core.
    # Inspect imports only, so example code in docstrings remains harmless.
    try:
        start = True
        package = False
        for tok in tokenize.generate_tokens(io.StringIO(text).readline):
            if tok.type in (tokenize.INDENT, tokenize.DEDENT, tokenize.COMMENT, tokenize.NL):
                continue
            if package and tok.type == tokenize.NAME and tok.string.startswith("moxi_"):
                yield f"{path}:{tok.start[0]}: core cannot import sibling package {tok.string}"
            package = start and tok.string in {"from", "import"}
            start = tok.type == tokenize.NEWLINE or tok.string == ";"
    except (IndentationError, tokenize.TokenError) as error:
        yield f"{path}: cannot check source: {error}"


def check(root):
    icons = (root / "src/moxi/tool_icons.mojo").read_text()
    host = (root / "native/ios/MoxiAppViewController").with_suffix(".m").read_text()
    tokens = re.findall(r'"(tool:[-a-z]+)"', icons)
    mapping = re.findall(r'@"(tool:[-a-z]+)"\s*:\s*@"([^"]+)"', host)
    if not tokens or sorted(tokens) != sorted(key for key, _ in mapping):
        yield "tool_icons and the Apple tool artwork map disagree"
    # Only dotted names are distinctive. Simple words such as "star" are
    # also legitimate document content and labels.
    symbols = {name for _, name in mapping if "." in name}
    paths = {path for directory in PORTABLE for path in (root / directory).rglob("*")}
    for path in sorted((root / "src/moxi").rglob("*.mojo")):
        yield from core_issues(path.relative_to(root), path.read_text())
    paths.update(root / name for name in (
        "src/moxi_math/view.mojo", "src/moxi_plot/axis_text.mojo",
    ))
    # Some teaching components live beside the primitives they exercise.
    # Their catalog source still belongs to the application boundary.
    catalog = root / "src/moxi_demo/demo_entry.mojo"
    if catalog.exists():
        paths.update(root / name for name in re.findall(
            r'^\s*"(src/moxi/[^"\n]+\.mojo)",$', catalog.read_text(), re.MULTILINE
        ))
    for path in sorted(paths):
        if not path.is_file():
            continue
        relative = path.relative_to(root)
        if relative.as_posix() in CPP:
            if re.search(r'__APPLE__|_WIN32|__linux__|extern "C"|#include.*(?:linux_window|AppKit|windows\.h|gtk/)', path.read_text()):
                yield f"{relative}: keep platform and ABI definitions in Moxi"
        elif path.suffix.lower() in NATIVE:
            yield f"{relative}: move native source or libraries into a shared backend"
        elif path.suffix in {".mojo", ".🔥"}:
            yield from source_issues(relative, path.read_text(), symbols)


if __name__ == "__main__":
    issues = list(check(ROOT))
    for issue in issues:
        print(issue, file=sys.stderr)
    sys.exit(bool(issues))
