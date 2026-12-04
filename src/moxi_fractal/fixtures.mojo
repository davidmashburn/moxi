"""Canonical workloads shared by the fractal benchmark and its contract tests."""

from std.collections import List


struct FractalBenchmarkFixture(ImplicitlyCopyable):
    """One preset/depth pair in the canonical fractal workload."""

    var preset_id: Int
    var depth: Int

    def __init__(out self, preset_id: Int, depth: Int):
        self.preset_id = preset_id
        self.depth = depth


def canonical_fractal_cases() -> List[FractalBenchmarkFixture]:
    """Return the canonical fractal preset/depth workload table."""
    var result = List[FractalBenchmarkFixture](capacity=6)
    result.append(FractalBenchmarkFixture(0, 5))
    result.append(FractalBenchmarkFixture(4, 4))
    result.append(FractalBenchmarkFixture(10, 5))
    result.append(FractalBenchmarkFixture(19, 4))
    result.append(FractalBenchmarkFixture(25, 4))
    result.append(FractalBenchmarkFixture(12, 4))
    return result^


def canonical_fractal_preset_ids() -> List[Int]:
    """Return the deterministic preset order for the fractal benchmark."""
    var result = List[Int](capacity=6)
    var cases = canonical_fractal_cases()
    for index in range(len(cases)):
        result.append(cases[index].preset_id)
    return result^


def canonical_fractal_depths() -> List[Int]:
    """Return the deterministic depth order for the fractal benchmark."""
    var result = List[Int](capacity=6)
    var cases = canonical_fractal_cases()
    for index in range(len(cases)):
        result.append(cases[index].depth)
    return result^
