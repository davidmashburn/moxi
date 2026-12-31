"""Sample dataset for the numerical workbench."""
from .plot_fixtures import make_plot_data_fixture
from moxi_plot.numeric_table import (
    CsvLoadResult, NumericTable as WorkbenchData, numeric_table_from_plot,
)


def make_workbench_fixture(row_count: Int = -1) -> WorkbenchData:
    """Build the shared plot fixture as a numeric workbench dataset."""
    var result = numeric_table_from_plot(make_plot_data_fixture(row_count))
    if result.field_index("value") >= 0:
        result.filter_field = "value"
    result.last_load = CsvLoadResult(True, "fixture", 0, result.row_count(), result.field_count(), 0, 0)
    return result^
