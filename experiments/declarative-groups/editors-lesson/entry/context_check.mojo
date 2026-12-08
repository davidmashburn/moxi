from moxi import BUTTON_KIND, Rect
from moxi.authoring import HandlerHost, deliver, update_model
from check import Trial, control, replace_alpha, add_alpha
from trial import Workspace


def main() raises:
    var app = Trial(HandlerHost(Workspace()), Rect(0, 0, 600, 1100))
    var alpha = String("/k1:1/k1:1/k5:group")
    var pin = alpha + "/k6:pinned/k1:2/k1:1"
    var apply = app.component.capture(control(app, pin + "/p3", BUTTON_KIND))
    var revert = app.component.capture(control(app, pin + "/p4", BUTTON_KIND))
    var beta_apply = app.component.capture(control(app, "/k1:1/k1:2/k5:group/k6:pinned/k1:2/k1:1/p3", BUTTON_KIND))
    if not deliver(app, app.component.capture(control(app, alpha + "/p1", BUTTON_KIND))):
        raise Error("failed to reverse Alpha drafts")
    if not deliver(app, apply) or app.component.root.document.title != "Alpha first":
        raise Error("pinned Apply missed the live document")
    if not deliver(app, beta_apply) or not deliver(app, revert):
        raise Error("failed to apply Beta or revert pinned Alpha")
    ref drafts = app.component.root.groups.entries[0].value.drafts.entries
    if drafts[1].value.text != "Beta first" or drafts[0].value.text != "Alpha second":
        raise Error("pinned Revert missed current context or changed a sibling")
    update_model(app, replace_alpha)
    update_model(app, add_alpha)
    for item in app.component.ui.controls:
        if item.active and item.path.startswith(alpha + "/k6:pinned/") and item.kind == BUTTON_KIND:
            raise Error("missing key still mounted a draft")
    if deliver(app, apply) or deliver(app, revert) or app.component.root.document.title != "Beta first":
        raise Error("deleted pin accepted stale action")
    print("PASS pinned Apply and Revert follow live context, missing key omits child and rejects stale actions")
