"""Detached allocation sessions; working edits and promoted history stay separate."""
from std.collections import List, Optional
from moxi.session_file import SessionFile, SessionState, session_encode
from model import Branch, Decision, Uses, Workbench

comptime SESSION_VERSION = 1
comptime CURRENT_DECISION = 0
comptime PREVIOUS_DECISION = 1


def uses_values(value: Uses) -> List[Int]:
    return List[Int]([value.gardens, value.grove, value.play])


def read_uses(values: List[Int]) raises -> Uses:
    if len(values) != 3:
        raise Error("Expected garden, grove and play values")
    return Uses(values[0], values[1], values[2])


def validate_goals(values: List[Int]) raises:
    var goals = read_uses(values)
    if goals.gardens not in (5, 6) or goals.grove not in (5, 6) or goals.play not in (4, 5):
        raise Error("Minimums are outside the allocation experiment")


struct WorkingSession(SessionState):
    var supply: Int
    var transfer: Int
    var goals: List[Int]
    var selected: Int
    var editing: Optional[Bool]
    var rationale: Optional[String]

    def __init__(out self):
        self.supply = -1
        self.transfer = -1
        self.goals = List[Int]()
        self.selected = -1
        self.editing = None
        self.rationale = None

    def __init__(out self, work: Workbench):
        self.supply = work.supply
        self.transfer = work.transfer
        self.goals = uses_values(work.goals)
        self.selected = work.selected.index
        self.editing = work.editing
        self.rationale = work.rationale

    def validate(self) raises:
        if self.supply not in (12, 13) or self.transfer not in (0, 1):
            raise Error("Invalid working supply or transfer")
        if self.selected < Branch.ORCHARD.index or self.selected > Branch.COMMONS.index:
            raise Error("Invalid working branch")
        validate_goals(self.goals)
        if not self.editing or not self.rationale:
            raise Error("Working page and rationale must be present")


struct FrozenSession(SessionState):
    var branch: Int
    var counts: List[Int]
    var minimums: List[Int]
    var reason: String

    def __init__(out self):
        self.branch = -1
        self.counts = List[Int]()
        self.minimums = List[Int]()
        self.reason = ""

    def __init__(out self, decision: Decision):
        self.branch = decision.branch.index
        self.counts = uses_values(decision.uses)
        self.minimums = uses_values(decision.minimums)
        self.reason = decision.reason

    def validate(self) raises:
        if self.branch < Branch.ORCHARD.index or self.branch > Branch.COMMONS.index:
            raise Error("Invalid frozen branch")
        var counts = read_uses(self.counts)
        validate_goals(self.minimums)
        for count in self.counts:
            if count < 0 or count > 13:
                raise Error("Invalid frozen count")
        var supply = counts.gardens + counts.grove + counts.play
        if supply not in (12, 13):
            raise Error("Invalid frozen allocation supply")
        if self.branch == Branch.ORCHARD.index:
            if counts.grove != 3 or counts.play != 3:
                raise Error("Invalid frozen Orchard allocation")
        elif self.branch == Branch.GLADE.index:
            if counts.grove != 6 or counts.play != 3:
                raise Error("Invalid frozen Glade allocation")
        elif not ((counts.grove == 4 and counts.play == 4) or (counts.grove == 5 and counts.play == 3)):
            raise Error("Invalid frozen Commons transfer")
        if not self.reason.strip():
            raise Error("A promoted decision must retain its reason")

    def decision(self) raises -> Decision:
        self.validate()
        return Decision(Branch(self.branch), read_uses(self.counts), read_uses(self.minimums), self.reason)


struct AllocationSession(SessionState):
    var version: Int
    var working: WorkingSession
    # The two slots are explicit even when no decision has been promoted.
    var history: List[Optional[FrozenSession]]
    var can_undo: Optional[Bool]

    def __init__(out self):
        self.version = 0
        self.working = WorkingSession()
        self.history = List[Optional[FrozenSession]]()
        self.can_undo = None

    def __init__(out self, work: Workbench):
        self.version = SESSION_VERSION
        self.working = WorkingSession(work)
        self.history = List[Optional[FrozenSession]]()
        if work.decision:
            self.history.append(Optional[FrozenSession](FrozenSession(work.decision.value())))
        else:
            self.history.append(Optional[FrozenSession]())
        if work.previous:
            self.history.append(Optional[FrozenSession](FrozenSession(work.previous.value())))
        else:
            self.history.append(Optional[FrozenSession]())
        self.can_undo = work.can_undo

    def validate(self) raises:
        if self.version != SESSION_VERSION:
            raise Error("Unsupported allocation session version")
        self.working.validate()
        if len(self.history) != 2 or not self.can_undo:
            raise Error("Expected decision, previous decision and undo state")
        for item in self.history:
            if item:
                item.value().validate()
        if self.can_undo.value() and not self.history[CURRENT_DECISION]:
            raise Error("Undoable promotion requires a frozen decision")
        if not self.can_undo.value():
            # Initially both slots are empty. Undo makes current equal previous.
            if session_encode(self.history[CURRENT_DECISION]) != session_encode(self.history[PREVIOUS_DECISION]):
                raise Error("Completed undo requires matching decision history")

    def workbench(self) raises -> Workbench:
        self.validate()
        var result = Workbench()
        result.supply = self.working.supply
        result.transfer = self.working.transfer
        result.goals = read_uses(self.working.goals)
        result.selected = Branch(self.working.selected)
        result.editing = self.working.editing.value()
        result.rationale = self.working.rationale.value()
        if self.history[CURRENT_DECISION]:
            result.decision = self.history[CURRENT_DECISION].value().decision()
        if self.history[PREVIOUS_DECISION]:
            result.previous = self.history[PREVIOUS_DECISION].value().decision()
        result.can_undo = self.can_undo.value()
        return result^


def save_workbench(work: Workbench, path: String) raises:
    SessionFile[AllocationSession](path).save(AllocationSession(work))


def restore_workbench(mut work: Workbench, path: String) raises -> Bool:
    var snapshot = AllocationSession()
    if not SessionFile[AllocationSession](path).restore(snapshot):
        return False
    var restored = snapshot.workbench()
    work = restored^
    return True
