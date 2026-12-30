from moxi_mindmap.model import *
from moxi_mindmap.codec import encode, decode
from moxi_mindmap.history import MapHistory, copy_forest, paste_forest
from std.collections import List

def check(value: Bool, message: String) raises:
    if not value:
        raise Error(message)

def check_escaped_forest() raises:
    var doc = MindMapDocument("Root")
    var branch = doc.create(doc.root, 0, "Branch")
    var payload = String("\\")
    while payload.byte_length() < MAX_TEXT:
        payload += payload.copy()
    for i in range(MAX_BYTES // (2 * MAX_TEXT)):
        _ = doc.create(branch, i, payload)
    doc.validate()
    var roots = List[Int]([branch])
    var clip = copy_forest(doc, roots)
    check(clip.byte_length() > MAX_BYTES, "escaped forest must exceed disk limit")
    var rejected = False
    try:
        _ = decode(clip)
    except:
        rejected = True
    check(rejected, "file decoder must retain its encoded limit")
    doc.erase(roots)
    var pasted = paste_forest(doc, doc.root, clip)
    check(copy_forest(doc, pasted) == clip, "escaped cut and paste round trip")


def main() raises:
    check_escaped_forest()
    with open("examples/19-days/19-days.moxi", "r") as sample:
        var original = sample.read()
        var ideas = decode(original)
        ideas.validate()
        check(len(ideas.topics) == 44 and len(ideas.children(ideas.root)) == 9, "19 Days hierarchy")
        check(encode(ideas) == original, "19 Days round trip")
    var doc = MindMapDocument("思考 · أفكار · ideas")
    var a = doc.create(1, 0, "A")
    var b = doc.create(1, 1, "B")
    var c = doc.create(a, 0, "Child\nline\t\\")
    doc.connect(c, b)
    doc.validate()
    check(encode(decode(encode(doc))) == encode(doc), "round trip")
    var history = MapHistory(doc)
    var candidate = doc
    candidate.move(List[Int]([a, c]), b, 0)
    check(history.commit(doc, candidate, 0), "commit")
    check(len(doc.children(b)) == 1 and doc.topics[doc.at(c)].parent == a, "normalized forest")
    check(history.restore(doc), "undo")
    check(doc.topics[doc.at(a)].parent == 1, "undo topology")
    var clip = copy_forest(doc, List[Int]([a, c]))
    candidate = doc
    var pasted = paste_forest(candidate, b, clip)
    check(len(pasted) == 1 and len(candidate.topics) == 6, "clipboard remaps IDs")
    candidate.erase(List[Int]([a, c]))
    check(len(candidate.links) == 0, "incident link removal")
    var rejected = False
    try:
        candidate = doc
        candidate.move(List[Int]([a]), c, 0)
    except:
        rejected = True
    check(rejected, "cycle rejection")
    print("mindmap model: round trip, ordered normalized moves, undo, clipboard, cycle and incident links PASS")
