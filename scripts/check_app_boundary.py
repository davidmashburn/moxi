#!/usr/bin/env python3
"""Catch platform dependencies in hosted applications and portable vector code."""
import io
import re
import sys
import tokenize
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PORTABLE = ("examples/mobile", "src/moxi_vector")
NATIVE = {".c", ".cc", ".cpp", ".cxx", ".h", ".hpp", ".m", ".mm", ".swift",
          ".metal", ".java", ".kt", ".rs", ".dll", ".dylib", ".so", ".a"}
HOST = re.compile(r"moxi_(?:app|host|ios|macos|android|win32)_\w+")
FORBIDDEN = re.compile(
    r"\b(?:ffi|external_call|DLHandle|CompilationTarget|UnsafePointer|MutUntrackedOrigin|ImmutUntrackedOrigin|"
    r"UIKit|AppKit|Cocoa|SwiftUI|Foundation|CoreGraphics|MetalKit|Win32|JNIEnv|"
    r"is_(?:macos|darwin|apple|ios|windows|linux|android)|target_os|os_is_\w+)\b"
    r"|@\s*export\b|\babi\s*\("
    r"|\b(?:import|from)\s+(?:\w+\s*\.\s*)*(?:native|platform|syscall|darwin|macos|ios|android|win32|posix)\b"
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
                if (HOST.fullmatch(value) or value in symbols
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
    for directory in PORTABLE:
        for path in sorted((root / directory).rglob("*")):
            if not path.is_file():
                continue
            relative = path.relative_to(root)
            if path.suffix.lower() in NATIVE:
                yield f"{relative}: move native source or libraries into a shared backend"
            elif path.suffix in {".mojo", ".🔥"}:
                yield from source_issues(relative, path.read_text(), symbols)


if __name__ == "__main__":
    issues = list(check(ROOT))
    for issue in issues:
        print(issue, file=sys.stderr)
    sys.exit(bool(issues))
