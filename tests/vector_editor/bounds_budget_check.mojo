"""Grow and Fit have independent tile costs. Neither chooses clipping for the user."""
from moxi.pixel_marquee import PixelMarquee
from moxi_vector.studio import Studio, PixelOrigin
from bounds_tools import BOUNDS, FIT, GROW
from pixel_tools import PixelJob


def main() raises:
    var book = Studio()
    book.add_pixel_layer(64,64)
    book.begin_pixels(1)
    book.planes[0].put(0,0,0x123456FF)
    assert book.commit_pixels()
    book.move_pixels(1,PixelOrigin(128,0))
    var revision = book.revision
    book.pixel_budget = book.pixel_bytes()
    book.begin_pixels(1)
    var job = PixelJob(book,BOUNDS,PixelMarquee.all(),64,64)
    for i in range(4):
        var id = Int32(FIT if i%2 else GROW)
        if job.bounds.value().change(id):
            job.rebuild_bounds(book)
        assert not job.ready
        job.advance_turn(book.planes[0])
        assert job.ready and book.pixel_target == 1
        assert book.planes[0].sample(0,0) == 0x123456FF and book.revision == revision
        if id == GROW:
            assert not job.turn and job.title() == "Grow unavailable"
        else:
            assert job.turn and not job.turn.value().result.tile_count()
            assert job.bounds.value().confirm() == "Clip all pixels"
    book.cancel_pixels()
    assert book.revision == revision and book.layers[1].origin == PixelOrigin(128,0)
    print("Passed independent Grow and Fit previews at zero free pixel bytes")
