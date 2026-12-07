from moxi import App, Rect, TEXT_INPUT_VIEW_KIND
from moxi.authoring import HandlerHost
from binding_check import main as check_queue
from drawer_check import edit, require
from notebook import Notebook


def main() raises:
    var app = App[HandlerHost[Notebook]](HandlerHost(Notebook()), Rect(0, 0, 640, 480))
    for i in range(app.view.child_count()):
        var node = app.view.child(i)
        if node.kind == TEXT_INPUT_VIEW_KIND:
            var index = app.component.ui.index(node.id)
            var field = app.component.ui.controls[index]
            var displayed = field.editor.text
            var label = node.semantics.label
            var packet = app.component.queue(edit(node.id, "!"))
            require(app.component.accepts(packet) and app.update(packet.event), "notebook edit rejected")
            var atlas = app.component.root.pages[0]
            var beacon = app.component.root.pages[1]
            require(atlas == "Notebook Atlas." and beacon == "Notebook Beacon.!",
                    "notebook delivery: Atlas=[" + atlas + "] Beacon=[" + beacon + "]")
            require(label == "Beacon page" and displayed == "Notebook Beacon.", "unexpected notebook document")
            print("PASS notebook read, caption and write through the shared editor")
            check_queue()
            return
    raise Error("missing notebook editor")
