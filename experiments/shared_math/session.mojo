"""A pair of independent AppKit editors exchanging Ymo document updates."""
from std.ffi import external_call
from moxi import App, Rect, WindowConfig
from moxi.event import Event, NONE_KIND, KEY_DOWN_KIND
from moxi.history import HISTORY_UNDO_ACTION, HISTORY_REDO_ACTION
from moxi.native_instance import MacOSWindowInstance
from moxi.macos import MacOSRenderer
from moxi_math import poll_math_event
from ymo.doc import Doc, can_undo, can_redo
from panel import Panel, LINK, BACK, FORWARD, IDLE
from replica import LEFT, replica, merge


struct Peer:
    var app: App[Panel]
    var window: MacOSWindowInstance
    var renderer: MacOSRenderer
    var doc: Doc
    var dirty: Bool
    var toggle: Bool

    def __init__(out self, author: Int, seed: List[UInt8]) raises:
        self.app = App(Panel(author), Rect(0, 0, 600, 560))
        self.window = MacOSWindowInstance()
        self.renderer = MacOSRenderer()
        self.doc = replica(author, seed)
        self.dirty = False
        self.toggle = False
        var title = String("Moxi   ·   ", "Alice" if author == LEFT else "Bob")
        self.window.open(WindowConfig(title, 600, 560), Float32(32 if author == LEFT else 648), 760)
        self.activate()

    def activate(self) raises:
        self.window.activate()
        if not external_call["moxi_math_select_window", Int32]():
            raise Error("Could not attach a math editor")

    def handle(mut self, event: Event) raises:
        var before = self.app.component.revision()
        var request = IDLE
        if event.target == HISTORY_UNDO_ACTION:
            request = BACK
        elif event.target == HISTORY_REDO_ACTION:
            request = FORWARD
        elif event.kind == KEY_DOWN_KIND:
            request = self.app.component.shortcut(event)
        if request == IDLE:
            if self.app.component.route(event):
                self.app.rebuild()
            else:
                _ = self.app.dispatch(event)
            request = self.app.component.take_request()
        if request == LINK:
            self.toggle = True
        if self.app.component.edit(self.doc, request, before):
            self.dirty = True
        if request != IDLE:
            self.app.rebuild()

    def drain(mut self) raises:
        self.activate()
        var event = poll_math_event()
        while event.kind != NONE_KIND:
            self.handle(event)
            event = poll_math_event()
        event = self.window.poll_event()
        while event.kind != NONE_KIND:
            self.handle(event)
            event = self.window.poll_event()

    def busy(self) -> Bool:
        return self.app.component.busy()

    def frame(mut self, peer: Panel, peer_open: Bool) raises:
        self.activate()
        var undoable = can_undo(self.doc)
        var redoable = can_redo(self.doc)
        self.app.component.set_controls(peer_open, undoable, redoable)
        self.window.set_history(undoable, redoable)
        self.app.rebuild()
        self.app.component.prepare(self.app.view)
        self.app.render(self.renderer)
        self.app.component.present(peer)


def step(mut a: Peer, mut b: Peer) raises -> Bool:
    if a.window.is_open():
        a.window.pump()
    elif b.window.is_open():
        b.window.pump()
    else:
        return False
    var left = a.window.is_open()
    var right = b.window.is_open()
    if left:
        a.drain()
    if right:
        b.drain()
    var repaint = (left and a.app.needs_frame()) or (right and b.app.needs_frame())
    if left and right:
        if a.toggle or b.toggle:
            a.toggle = False
            b.toggle = False
            var live = not a.app.component.connected
            a.app.component.set_connection(live)
            b.app.component.set_connection(live)
            repaint = True
        if a.app.component.connected and (a.dirty or b.dirty) and not a.busy() and not b.busy():
            try:
                var tree = merge(a.doc, b.doc, a.dirty and b.dirty)
                if b.dirty:
                    a.app.component.apply_tree(tree)
                if a.dirty:
                    b.app.component.apply_tree(tree)
                a.dirty = False
                b.dirty = False
            except e:
                print("Sync paused:", e)
                a.app.component.set_connection(False, True)
                b.app.component.set_connection(False, True)
            repaint = True
    if left and (repaint or a.app.component.peer_open != right):
        a.frame(b.app.component, right)
    if right and (repaint or b.app.component.peer_open != left):
        b.frame(a.app.component, left)
    return True
