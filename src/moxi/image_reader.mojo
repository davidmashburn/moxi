"""Select a portable pixel decoder without rewinding the underlying file."""
from .image_stream import ImageSource, ImageStream, MAX_IMAGE_BYTES
from .jpeg import decode_jpeg
from .jpeg_header import is_jpeg
from .png import decode_png, is_png
from .pixel_tiles import PixelPlane


def is_image(prefix: Span[UInt8, _]) -> Bool:
    return is_png(prefix) or is_jpeg(prefix)


def read_image[R: ImageSource](var source: R, budget: Int) raises -> PixelPlane:
    var input = ImageStream[R](source^)
    # Each decoder validates its entire signature, even after a short read.
    if input.peek() == 255:
        return decode_jpeg(input^,budget)
    return decode_png(input^,budget)
