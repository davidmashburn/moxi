"""The editor owns the bindings, titles and enabled state."""
from moxi import app_host as h

comptime KEY_UNDO = 1
comptime KEY_REDO = 2
comptime KEY_BRUSH = 3
comptime KEY_ERASER = 4
comptime KEY_NODES = 5
comptime KEY_FIT = 6
comptime KEY_LAYERS = 7
comptime KEY_FOCUS = 8
comptime KEY_EXPORT = 9
comptime KEY_PEN = 10
comptime KEY_BOX = 11
comptime KEY_DUPLICATE = 12
comptime KEY_DELETE = 13
comptime KEY_ESCAPE = 14
comptime KEY_HAND = 15
comptime KEY_LARGER = 16
comptime KEY_SMALLER = 17
comptime KEY_ACTUAL = 18
comptime KEY_SELECTION = 19
comptime KEY_AGAIN = 20
comptime ALL = (1 << KEY_AGAIN)-1
comptime NAVIGATION = (1 << KEY_ACTUAL)-(1 << KEY_ESCAPE)


def publish(mask: Int):
    if h.needs_shortcuts():
        h.shortcut(KEY_UNDO, ord("z"), h.SHORTCUT_PRIMARY, "Undo Ink")
        h.shortcut(KEY_REDO, ord("z"), h.SHORTCUT_PRIMARY | h.SHORTCUT_SHIFT, "Redo Ink")
        h.shortcut(KEY_BRUSH, ord("b"), 0, "Brush")
        h.shortcut(KEY_ERASER, ord("e"), 0, "Eraser")
        h.shortcut(KEY_NODES, ord("n"), 0, "Edit Nodes")
        h.shortcut(KEY_FIT, ord("0"), h.SHORTCUT_PRIMARY, "Fit Page")
        h.shortcut(KEY_LAYERS, ord("l"), 0, "Layers")
        h.shortcut(KEY_FOCUS, h.SHORTCUT_TAB, 0, "Hide Controls")
        h.shortcut(KEY_EXPORT, ord("e"), h.SHORTCUT_PRIMARY | h.SHORTCUT_SHIFT, "Export SVG")
        h.shortcut(KEY_PEN, ord("p"), 0, "Pen")
        h.shortcut(KEY_BOX, ord("v"), 0, "Box Select")
        h.shortcut(KEY_DUPLICATE, ord("d"), h.SHORTCUT_PRIMARY, "Duplicate Selection")
        h.shortcut(KEY_DELETE, h.SHORTCUT_DELETE, 0, "Delete Selection")
        h.shortcut(KEY_ESCAPE, h.SHORTCUT_ESCAPE, 0, "Cancel or Dismiss")
        h.shortcut(KEY_HAND, ord("h"), 0, "Toggle Pan")
        h.shortcut(KEY_LARGER, ord("="), 0, "Zoom In")
        h.shortcut(KEY_SMALLER, ord("-"), 0, "Zoom Out")
        h.shortcut(KEY_ACTUAL, ord("1"), 0, "Actual Size")
        h.shortcut(KEY_SELECTION, ord("3"), 0, "Fit Selection")
        h.shortcut(KEY_AGAIN, ord("t"), 0, "Transform Again")
    h.enable_shortcuts(mask)
