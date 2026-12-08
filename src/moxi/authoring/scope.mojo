"""A keyed lifetime for controls emitted on the original UI inside a with block."""
from .runtime import UI


struct KeyedScope[S: ImplicitlyCopyable, C: ImplicitlyCopyable, origin: MutOrigin]:
    """Balance begin_scope and end_scope on the caller's declaration builder.

    Use a stable, nonempty sibling key for a presentation that can move.
    Emit controls on the original ui inside the with block.
    """
    var ui: Pointer[UI[Self.S, Self.C], Self.origin]
    var key: String

    def __init__(out self, ref[Self.origin] ui: UI[Self.S, Self.C], key: String):
        self.ui = Pointer(to=ui)
        self.key = key

    def __enter__(self):
        self.ui[].begin_scope(self.key)

    def __exit__(self):
        self.ui[].end_scope()
