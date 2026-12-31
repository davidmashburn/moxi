"""Open the portable writer's output with Python's independent ZIP reader."""
import sys
import zipfile


with zipfile.ZipFile(sys.argv[1]) as archive:
    assert archive.testzip() is None
    assert archive.namelist() == [f"data/風{i}.png" for i in range(128)]
    for i, item in enumerate(archive.infolist()):
        assert item.compress_type == zipfile.ZIP_STORED
        assert item.date_time == (1980, 1, 1, 0, 0, 0)
        assert archive.read(item) == bytes([i]) * (19 * i)
print("Verified stored ZIP names, order, dates and every byte with zipfile")
