"""Python value-boundary API for Moxi.

The package deliberately has no Mojo runtime dependency.  ``PlotSpec`` is the
same compact JSON contract emitted by the Mojo package, while ``Figure`` is a
portable reference renderer for notebooks, scripts, and export pipelines.
"""

from .component import RedoButton, UndoButton
from .figure import Figure, BackendCapabilities, plot, render
from .history import History, HistoryMode, Undo
from .host import run
from .session import SessionFile
from .spec import CATALOG_MARKS, PlotSpec, PLOT_MARKS, PLOT_SPEC_VERSION

__version__ = "0.6.0"

__all__ = [
    "BackendCapabilities",
    "CATALOG_MARKS",
    "Figure",
    "History",
    "HistoryMode",
    "PLOT_MARKS",
    "PLOT_SPEC_VERSION",
    "PlotSpec",
    "RedoButton",
    "SessionFile",
    "Undo",
    "UndoButton",
    "plot",
    "render",
    "run",
]
