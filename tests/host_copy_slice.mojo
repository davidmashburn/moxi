"""A host turn is bounded even for skipped records and coarse timers."""
from moxi.host_documents import (
    COPY_DONE, COPY_FAILED, COPY_MORE, COPY_SLICE_NS, COPY_SLICE_STEPS, continue_copy,
)


def main():
    for step in range(1, COPY_SLICE_STEPS+1):
        assert continue_copy(COPY_MORE, step, 0) == (step < COPY_SLICE_STEPS)
        assert not continue_copy(COPY_FAILED, step, 0)
        assert not continue_copy(COPY_DONE, step, 0)
        assert not continue_copy(Int32(-1), step, 0)
    assert continue_copy(COPY_MORE, 1, COPY_SLICE_NS-1)
    assert not continue_copy(COPY_MORE, 1, COPY_SLICE_NS)
    assert not continue_copy(COPY_MORE, 1, -1)
    print("Passed host copy slice time, call and terminal boundaries")
