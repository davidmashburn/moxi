"""Stage one native replay without borrowing frames from a previous run."""

from contextlib import contextmanager
from pathlib import Path
from tempfile import TemporaryDirectory

from demo_slideshows import load_manifest, render


@contextmanager
def staged_gallery(destination, sidecars=()):
    """Publish only validated output. Leave unrelated gallery files in place."""
    destination.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=destination.parent) as work:
        stage = Path(work) / destination.name
        stage.mkdir()
        yield stage
        manifest = load_manifest(stage / "manifest.json")
        frames = [slide["image"] for slide in manifest["slides"]]
        if (frames != manifest["capture_sequence"] or len(set(frames)) != len(frames)
                or set(frames) != {p.name for p in stage.glob("*.png")}):
            raise ValueError("Native replay and manifest must contain the same unique frames")
        (stage / "index.html").write_text(render(manifest))
        names = [*frames, *sidecars, "index.html", "manifest.json"]
        if not all((stage / name).is_file() for name in names):
            raise ValueError("Missing native gallery output")
        destination.mkdir(exist_ok=True)
        for name in names:
            (stage / name).replace(destination / name)
