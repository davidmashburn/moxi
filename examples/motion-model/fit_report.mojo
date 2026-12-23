"""Headless V01 fit receipt. Inspection never applies a preview."""
from std.sys import argv
from model import *


struct FitReceipt(ImplicitlyCopyable):
    var before: Parameters
    var proposal: Parameters
    var target: List[Float64]
    var state: SolveState
    var revision: Int
    var evaluated: Int
    var rank: Int
    var candidate_count: Int
    var best_error: Float64

    def __init__(out self, studio: Studio) raises:
        if studio.search.revision != studio.revision:
            raise Error("Receipt requires the current document revision")
        if studio.search.state != SolveState.READY and studio.search.state != SolveState.FAILED:
            raise Error("Receipt requires a completed grid search")
        self.before = studio.doc.parameters
        self.proposal = studio.visible_parameters()
        self.target = studio.search.target.copy()
        self.state = studio.search.state
        self.revision = studio.revision
        self.evaluated = studio.search.next
        self.rank = studio.search.selected
        self.candidate_count = len(studio.search.choices)
        self.best_error = studio.search.best_error

    def __init__(out self, *, copy: Self):
        self.before = copy.before
        self.proposal = copy.proposal
        self.target = copy.target.copy()
        self.state = copy.state
        self.revision = copy.revision
        self.evaluated = copy.evaluated
        self.rank = copy.rank
        self.candidate_count = copy.candidate_count
        self.best_error = copy.best_error

    def write(self):
        print("V01 fit receipt: frozen revision", self.revision)
        print("SCOPE", self.evaluated, "of", SEARCH_SIZE, "pairs; peak 20..80 deg step 5; turn 0.5..1.5 s step 0.125")
        print("CRITERION nine quarter-second knots; RMS <=", FIT_TOLERANCE, "deg; no continuous-curve guarantee")
        print("BEFORE", self.before.peak, self.before.turn, "(peak deg, turn eighth-seconds)")
        print("RMS_BEFORE", fit_error(self.before, self.target))
        if self.state == SolveState.FAILED:
            print("OUTCOME no fit in this finite grid; no claim of impossibility outside it")
            print("BEST_GRID_RMS", self.best_error)
            print("KNOT_COLUMNS index time target before before_error")
        else:
            print("OUTCOME preview only; implementation and history unchanged")
            print("PROPOSED", self.proposal.peak, self.proposal.turn, "(peak deg, turn eighth-seconds)")
            print("RANK", self.rank + 1, "of", self.candidate_count, "retained candidates (at most three)")
            print("RMS_PROPOSED", fit_error(self.proposal, self.target))
            print("KNOT_COLUMNS index time target before before_error proposed proposed_error")
        for i in range(KNOTS):
            var time = Float64(i) / 4
            var before = self.before.angle(time)
            if self.state == SolveState.FAILED:
                print("KNOT", i, time, self.target[i], before, before - self.target[i])
            else:
                var after = self.proposal.angle(time)
                print("KNOT", i, time, self.target[i], before, before - self.target[i], after, after - self.target[i])
        print("ERROR_SIGN predicted minus desired, in degrees; endpoint errors are pinned to zero")


def complete(mut studio: Studio):
    while studio.search.state == SolveState.RUNNING:
        _ = studio.tick(0)


def main() raises:
    var args = argv()
    if len(args) != 1 and len(args) != 2 and len(args) != 9:
        raise Error("Usage: fit_report [candidate-index-0..2 [seven interior integer knot angles -20..120]]")
    var studio = Studio()
    studio.formalize()
    var rank = Int(args[1]) if len(args) > 1 else 0
    if rank < 0 or rank > 2:
        raise Error("Candidate index must be 0..2")
    if len(args) == 9:
        for i in range(1, KNOTS - 1):
            var angle = Int(args[i + 1])
            if angle < -20 or angle > 120:
                raise Error("Interior target angles must be -20..120 degrees")
            studio.knot = i
            studio.edit_target(Float64(angle))
    studio.request()
    complete(studio)
    if studio.search.state == SolveState.READY:
        if rank >= len(studio.search.choices):
            raise Error("Requested candidate was not retained by this search")
        studio.search.selected = rank
    var receipt = FitReceipt(studio)
    receipt.write()
