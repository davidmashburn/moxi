from std.ffi import external_call
from moxi_math import open_math_font, close_math_font, MathEditorState
from replica import LEFT, RIGHT, INITIAL, seed_update
from session import Peer, step


def main() raises:
    open_math_font("assets/math/STIXTwoMath-Regular.otf")
    try:
        var seed = seed_update(MathEditorState(INITIAL).document)
        var a = Peer(LEFT, seed)
        var b = Peer(RIGHT, seed)
        while step(a, b):
            _ = external_call["usleep", Int32](UInt32(16000))
    finally:
        close_math_font()
