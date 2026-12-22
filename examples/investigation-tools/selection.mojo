"""Opt-in import of Data Workbench's selected CSV for sensor-curve-v1."""
from moxi_demo.workbench_data import WorkbenchData
from cohort import THRESHOLD
from model import Investigation

comptime MAX_SELECTION_BYTES = 1024
comptime SELECTION_OPTION = "--selection"
comptime SAMPLE_FIELD = "sample"
comptime READING_FIELD = "reading"


def investigation_from_selection(csv: String) raises -> Investigation:
    """Resolve a frozen subset against the original sample axis, never CSV offsets."""
    if csv.byte_length() > MAX_SELECTION_BYTES:
        raise Error("Sensor selection exceeds 1 KiB")
    var selected = WorkbenchData()
    var loaded = selected.load_csv_text(csv)
    if not loaded.accepted:
        raise Error(String("Invalid workbench selection: ", loaded.message))
    if (
        selected.field_count() != 2
        or selected.field_name(0) != SAMPLE_FIELD
        or selected.field_name(1) != READING_FIELD
    ):
        raise Error("Expected key,sample,reading from the sensor workbench")
    var model = Investigation()
    if selected.row_count() == 0 or selected.row_count() > len(model.notebook.rows):
        raise Error("Expected a nonempty sensor selection")
    # The export includes hidden selections. Reject anything outside the
    # agreed reading > 69 filter, even when its ID and sample are genuine.
    for i in range(len(model.notebook.rows)):
        var row = model.notebook.rows[i]
        var source = selected.source_index_for_key(row.id)
        if source < 0:
            continue
        if row.reading < THRESHOLD:
            raise Error("Selection includes a reading below 70. Clear hidden selections and export again.")
        if (
            not selected.value_is_valid(SAMPLE_FIELD, source)
            or not selected.value_is_valid(READING_FIELD, source)
            or selected.value_at(SAMPLE_FIELD, source) != Float32(i)
            or selected.value_at(READING_FIELD, source) != Float32(row.reading)
        ):
            raise Error("Stale sample or reading for sensor-curve-v1")
        _ = selected.select_key(row.id)
        model.members.append(row.id)
    if len(model.members) != selected.row_count():
        raise Error("Unknown sensor key in selection")
    # Round-trip the public exporter to require explicit keys, the exact
    # schema and canonical numbers (including changes lost to Float32 rounding).
    if selected.export_selected_csv() != csv:
        raise Error("Expected an unmodified key,sample,reading workbench export")
    return model^


def load_selection(path: String) raises -> Investigation:
    with open(path, "r") as source:
        return investigation_from_selection(source.read(MAX_SELECTION_BYTES + 1))
