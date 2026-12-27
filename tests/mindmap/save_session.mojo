"""Headless native-loop persistence transitions against real local storage."""
from std.sys import argv
from moxi_mindmap.model import MindMapDocument, TopicStyle
from moxi_mindmap.application import MindMapApp
from moxi_mindmap.commands import MapCommand
from moxi_mindmap.codec import encode
from moxi_mindmap.storage import LocalFile, LocalSession, destination_file, import_mm


def require(value: Bool, message: String) raises:
    if not value:
        raise Error(message)


def rejected(mut session: LocalSession, doc: MindMapDocument, generation: Int, var candidate: LocalFile) raises:
    var failed = False
    try:
        session.save_as(doc, generation, candidate^)
    except:
        failed = True
    require(failed, "Expected save failure")


comptime INTERRUPT = "--interrupt"
comptime OPEN = "--open"
comptime RECOVER = "--recover"
comptime SYNC_FAILURE = "--sync-failure"
comptime DURABILITY_WARNING = "Saved, directory durability could not be confirmed"


def check_recovery_warning(root: String) raises:
    var doc = MindMapDocument("Unsaved changes")
    var session = LocalSession()
    session.file = LocalFile(root + "/warning.moxi")
    var warning = session.recover(doc, 1)
    require(DURABILITY_WARNING in warning, "Lost the adjacent snapshot warning")
    var adjacent = LocalFile(session.file.path)
    require(encode(adjacent.load(True)) == encode(doc), "Could not reopen adjacent snapshot")
    session.file = LocalFile()
    session.draft = LocalFile(root + "/warning-draft.moxi")
    warning = session.recover(doc, 2)
    require(DURABILITY_WARNING in warning, "Lost the private snapshot warning")
    session.file = LocalFile(root + "/missing/warning.moxi")
    warning = session.recover(doc, 3)
    require(DURABILITY_WARNING in warning and session.draft.path + ".recovery" in warning,
            "Lost the warning or recovery location after fallback")
    require(session.recovered_generation == 3 and session.saved_generation == 0,
            "Recovery warning changed save ownership")
    var draft = LocalFile(session.draft.path)
    require(encode(draft.load(True)) == encode(doc), "Could not reopen private snapshot")
    print("PASS directory sync warnings after recovery")



def journey(root: String, phase: String) raises:
    # Each phase runs in a new process. Only the saved map and its sidecars
    # cross the boundary, never the app's history or revision tokens.
    var path = root + "/journey.moxi"
    var source = root + "/original.MM"
    var session = LocalSession(-1)
    if phase == INTERRUPT:
        var imported = import_mm(source)
        var map = MindMapApp(imported[0])
        require("Icons retained as inert names" in imported[1], "Missing icon loss report")
        var reserved = False
        try:
            _ = destination_file(source)
        except:
            reserved = True
        require(reserved, "Save As accepted the imported source")
        session.draft = LocalFile(root + "/import.moxi")
        _ = session.recover(map.doc, map.history.generation)
        var candidate = map.doc
        for i in range(128):
            _ = candidate.create(3, i, String("枝 ", i))
        candidate.topics[candidate.at(4)].text = "A long uneven label · العربية · 日本語 · café é 🙂 · field observations and next steps"
        candidate.topics[candidate.at(4)].note = "First line\n第二行\t\\"
        _ = map.commit(candidate, "Edit imported branch")
        map.select(4)
        map.execute(MapCommand.STYLE)
        map.execute(MapCommand.SPACE_MORE)
        _ = session.recover(map.doc, map.history.generation)
        session.save_as(map.doc, map.history.generation, destination_file(path))
        _ = session.recover(map.doc, map.history.generation)
        candidate = map.doc
        candidate.move([4], 1, 0)
        candidate.topics[candidate.at(4)].note += " · unsaved"
        map.expected = map.history.generation
        _ = map.commit(candidate, "Reorder and annotate")
        _ = session.recover(map.doc, map.history.generation)
        # Exit without an explicit save of the latest generation.
        print("PASS interrupted with reordered, annotated snapshot")
        return

    var incoming = LocalFile(path)
    var saved = incoming.load()
    require(saved.topics[0].children[0] == 2 and saved.topics[saved.at(4)].note == "First line\n第二行\t\\", "Saved copy changed")
    if phase == OPEN:
        var draft = LocalFile(root + "/import.moxi")
        require(encode(draft.load(True)) == encode(saved), "Edits before first Save lost")
        var map = MindMapApp(saved)
        session.adopt_loaded(incoming^, map.history.generation, False)
        require("Recover" in session.file.report, "Open did not offer pending recovery")
        session.draft = LocalFile(root + "/fallback.moxi")
        require(session.recover(map.doc, map.history.generation) == "", "Open wrote an unnecessary draft")
        var check = LocalFile(path)
        require(check.load(True).topics[0].children[0] == 4, "Open destroyed pending recovery")
        map.select(4)
        map.execute(MapCommand.SPACE_MORE)
        require(session.recover(map.doc, map.history.generation) != "", "Expected private draft fallback")
        require(encode(session.draft.load(True)) == encode(map.doc), "New edits stranded")
        rejected(session, map.doc, map.history.generation, destination_file(path))
        print("PASS ordinary Open and later edits preserve pending recovery")
        return

    require(phase == RECOVER, "Unknown journey phase")
    var map = MindMapApp(incoming.load(True))
    session.adopt_loaded(incoming^, map.history.generation, True)
    session.draft = LocalFile(root + "/unexpected.moxi")
    require(session.saved_generation != map.history.generation, "Recovery falsely marked saved")
    var fallback = LocalFile(root + "/fallback.moxi")
    var later = fallback.load(True)
    require(later.topics[later.at(4)].spacing == 40, "Later edits unavailable after restart")
    var competing = LocalFile(path)
    _ = competing.load(True)
    var expected = saved
    expected.move([4], 1, 0)
    expected.topics[expected.at(4)].note += " · unsaved"
    require(encode(map.doc) == encode(expected), "Recovered content or ordering changed")
    var branch = map.doc.topics[map.doc.at(4)]
    var leaf = map.doc.topics[map.doc.at(3)]
    require(branch.spacing == 20 and branch.style == TopicStyle.IDEA and "العربية · 日本語" in branch.text, "Lost placement, style or label")
    require(leaf.folded and len(leaf.children) == 128 and leaf.link == "https://example.org", "Lost folded subtree or link")
    require(map.doc.links[0].source == 4 and map.doc.links[0].target == 3 and map.doc.links[0].label == "related", "Lost crosslink")
    map.select(4)
    map.execute(MapCommand.SPACE_MORE)
    require(session.recover(map.doc, map.history.generation) == "", "Recovered session lost ownership")
    var check = LocalFile(path)
    var stale = LocalSession()
    stale.adopt_loaded(competing^, 0, True)
    rejected(stale, saved, 1, destination_file(path))
    require(encode(check.load()) == encode(saved), "Recovery overwrote saved file")
    require(encode(check.load(True)) == encode(map.doc), "Recovered session could not continue")
    session.save_as(map.doc, map.history.generation, destination_file(path))
    require(encode(check.load()) == encode(map.doc), "Explicit save after recovery failed")
    print("PASS fresh recovery, subsequent edit and explicit save")


def check_provisional_recovery(root: String, command: MapCommand) raises:
    var doc = MindMapDocument("Recovery")
    var branch = doc.create(doc.root, 0, "Existing branch")
    var map = MindMapApp(doc)
    var session = LocalSession(map.history.generation)
    var path = root + "/insertion-" + String(command.value) + ".moxi"
    session.draft = LocalFile(path)
    map.select(branch)
    map.execute(MapCommand.STYLE)
    var generation = map.history.generation
    var committed = encode(map.doc)
    require(generation == 1, "Expected an edit awaiting recovery")
    map.execute(command)
    require(map.provisional and encode(map.doc) != committed, "Missing insertion preview")
    _ = session.recover(map.committed_document(), map.history.generation)
    var draft = LocalFile(path)
    require(encode(draft.load(True)) == committed, "Provisional insertion leaked into recovery")
    var cancelled = map.committed_document()
    # Escape still reserves the provisional ID for the live history.
    cancelled.next_id = map.doc.next_id
    map.finish_edit(cancel=True)
    require(map.history.generation == generation and encode(map.doc) == encode(cancelled), "Cancel changed committed state")
    _ = session.recover(map.committed_document(), map.history.generation)
    require(encode(draft.load(True)) == committed, "Cancelled insertion survived recovery")

    map.select(branch)
    map.execute(command)
    var created = map.edit_id
    map.finish_edit()
    _ = session.recover(map.committed_document(), map.history.generation)
    require(map.history.generation == generation + 1 and map.doc.contains(created), "Insertion did not commit")
    require(encode(draft.load(True)) == encode(map.doc), "Committed insertion missing from recovery")


def main() raises:
    var root = argv()[1]
    if len(argv()) == 3 and argv()[2] == SYNC_FAILURE:
        check_recovery_warning(root)
        return
    if len(argv()) == 3:
        journey(root, argv()[2])
        return
    check_provisional_recovery(root, MapCommand.CHILD)
    check_provisional_recovery(root, MapCommand.SIBLING)
    check_provisional_recovery(root, MapCommand.PREVIOUS)
    check_provisional_recovery(root, MapCommand.PARENT)
    var session = LocalSession()
    session.draft = LocalFile(root + "/draft.moxi")
    var doc = MindMapDocument("First edit")
    require(session.recover(doc, 1) == "", "Ordinary recovery should be quiet")
    var draft_path = session.draft.path
    var draft_digest = session.draft.digest
    rejected(session, doc, 1, destination_file(root + "/missing/map.moxi"))
    require(session.file.path == "" and session.saved_generation == 0, "Failed first save adopted destination or marked saved")
    require(session.draft.path == draft_path and session.draft.digest == draft_digest, "Failed first save changed draft")
    # The loop attempts recovery separately even when Save or its chooser fails.
    doc = MindMapDocument("Edit after failed save")
    _ = session.recover(doc, 2)
    var recovered = LocalFile(draft_path)
    require(encode(recovered.load(True)) == encode(doc), "Failed save stranded later draft edits")
    rejected(session, doc, 2, LocalFile())
    require(session.file.path == "" and session.saved_generation == 0, "Cancelled Save changed session")
    var cancelled = False
    try:
        _ = destination_file("")
    except:
        cancelled = True
    require(cancelled, "Empty chooser result was accepted")
    var reserved = False
    try:
        _ = destination_file(draft_path + ".recovery")
    except:
        reserved = True
    require(reserved, "Save destination was silently redirected from a recovery file to its base")
    doc = MindMapDocument("Edit after cancel")
    _ = session.recover(doc, 3)
    require(encode(recovered.load(True)) == encode(doc), "Cancelled save stranded draft recovery")
    session.save_as(doc, 3, destination_file(root + "/saved.moxi"))
    require(session.file.path == root + "/saved.moxi" and session.saved_generation == 3, "Retry failed to adopt successful destination")
    require(session.draft.path == draft_path, "Successful save discarded prior recovery path")
    _ = session.recover(doc, 3)
    recovered = LocalFile(session.file.path)
    require(encode(recovered.load(True)) == encode(doc), "Successful Save did not establish adjacent recovery")

    # Replacement confirmation snapshots an existing destination, including a
    # file other than the open document. A later external write still rejects it.
    var existing = LocalFile(root + "/existing.moxi")
    existing.save(MindMapDocument("Existing content"))
    session.save_as(doc, 3, destination_file(existing.path))
    require(session.file.path == existing.path, "Confirmed existing destination not adopted")
    var stale = destination_file(root + "/race.moxi")
    var external = LocalFile(root + "/race.moxi")
    var external_doc = MindMapDocument("External writer")
    external.save(external_doc)
    rejected(session, doc, 4, stale^)
    require(encode(external.load()) == encode(external_doc), "Destination revision guard overwrote external writer")
    require(session.file.path == existing.path and session.saved_generation == 3, "Failed Save As changed prior file")

    # Open-file conflict: ordinary Save and Save As to that same path both keep
    # the original expected revision. Draft recovery and another path escape it.
    external = LocalFile(session.file.path)
    _ = external.load()
    external.save(external_doc)
    doc = MindMapDocument("Local unsaved work")
    var failed = False
    try:
        session.save(doc, 4)
    except:
        failed = True
    require(failed and session.saved_generation == 3, "Open-file external change not guarded")
    rejected(session, doc, 4, destination_file(session.file.path))
    require(encode(external.load()) == encode(external_doc), "Reselecting open path bypassed revision guard")
    var warning = session.recover(doc, 4)
    require(warning != "" and session.recovered_generation == 4, "Open-file conflict did not report draft fallback")
    recovered = LocalFile(draft_path)
    require(encode(recovered.load(True)) == encode(doc), "Open-file conflict stranded edits")
    rejected(session, doc, 4, destination_file(root + "/missing/retry.moxi"))
    require(session.file.path == existing.path and session.draft.path == draft_path, "Failed alternate destination changed active paths")
    session.save_as(doc, 4, destination_file(root + "/rescued.moxi"))
    require(session.saved_generation == 4 and session.file.path == root + "/rescued.moxi", "Save As failed to escape external conflict")
    require(encode(external.load()) == encode(external_doc), "Save As altered original external file")
    print("PASS shared native save session: failed first save, cancel, retry, draft recovery, existing replacement, revision race, open conflict and Save As escape")
