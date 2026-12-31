"""Take home the committed strokes of one local Duet canvas."""

from moxi_vector.sized_svg import SizedDrawingSvg
from moxi_vector.studio import Studio, _SvgText
from moxi_vector.svg_stream import SvgStream
from duet import Duet, FIRST, SECOND, SIDE


# Match examples/mobile/vector-editor/export_svg.mojo and Files → Open artwork.
comptime _MAX_SVG_BYTES = 256 * 1024 * 1024


@no_inline
def _encode(studio: Studio) raises -> String:
    var stream = SvgStream[_SvgText](_SvgText(), _MAX_SVG_BYTES)
    var writer = SizedDrawingSvg(studio, SIDE, SIDE, _MAX_SVG_BYTES)
    while not writer.advance(stream, studio):
        pass
    var result = String()
    swap(result, stream.sink.text)
    return result^


@no_inline
def drawing_svg(app: Duet, artist: Int) raises -> String:
    """Return editable Ink SVG. The host owns consent and file handling."""
    if artist != FIRST and artist != SECOND:
        raise Error("Unknown Duet canvas")
    return _encode(app.picture(artist))
