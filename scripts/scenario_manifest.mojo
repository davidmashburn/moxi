"""Emit the canonical scenario registry for repository-level checks."""

from moxi_demo.demo_entry import DemoCatalog
from moxi_demo.scenarios import canonical_scenarios


def main():
    var catalog = DemoCatalog()
    for index in range(catalog.count()):
        var demo = catalog.entry(index)
        print("DEMO|", demo.task, "|", demo.source, "|", catalog.scenario_id_for(index))
    var registry = canonical_scenarios()
    for index in range(registry.count()):
        var scenario = registry.entry(index)
        print(
            "SCENARIO|",
            scenario.id,
            "|",
            scenario.fixture,
            "|",
            scenario.source,
            "|",
            scenario.task,
            "|",
            scenario.test_source,
            "|",
            scenario.benchmark_source,
            "|",
            scenario.golden_names,
            "|",
            scenario.fixture_size,
            "|",
            scenario.fixture_seed,
        )
