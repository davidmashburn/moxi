from moxi_vector.ink import InkSample, InkState, LiveInk
from moxi_vector.studio import Studio, plain_svg


def check_cancel_storage() raises:
    var live = LiveInk()
    live.reserve(512)
    live.begin()
    assert live.append(InkSample(1, 1, 1))
    live.cancel()
    assert min(live.samples.capacity(), live.points.capacity(), live.quads.capacity()) >= 512

    var book = Studio()
    var revision = book.revision
    assert book.start(InkSample(1, 11, 5))
    for i in range(2, 16386):
        assert book.live.append(InkSample(i, Float64(i), 15))
    assert book.live.append_prediction(InkSample(16386, 10, 11))
    book.cancel()
    assert not book.active and book.live.state == InkState.CANCELLED
    assert book.revision == revision and not len(book.marks)
    assert not (book.live.samples.capacity() + book.live.points.capacity() + book.live.quads.capacity())
    assert not (len(book.live.predictions) + len(book.live.predicted_points) + len(book.live.predicted_quads))
    assert book.start(InkSample(1, 29, 32))
    book.commit()
    assert book.marks[0].points.capacity() == 1
    book.undo()
    book.redo()
    assert len(book.marks[0].points) == 1 and book.marks[0].points[0].x == 29


def main() raises:
    check_cancel_storage()
    var book = Studio()
    assert book.start(InkSample(1, 11, 5))
    assert book.live.append(InkSample(2, 26, 15))
    book.commit()
    assert book.start(InkSample(1, 15, 15, 0.1))
    assert book.live.append(InkSample(2, 25, 35, 0.8))
    assert book.live.append_prediction(InkSample(3, 999, 999))
    book.commit()
    book.undo()
    assert len(book.marks) == 1 and len(book.undone) == 1
    book.redo()
    assert len(book.marks[1].points) == 2
    assert book.start(InkSample(1, 50, 50))
    book.commit()
    book.undo()
    assert book.start(InkSample(1, 49, 49))
    book.cancel()
    assert len(book.undone) == 1
    assert book.start(InkSample(1, 44, 44))
    book.commit()
    assert not len(book.undone) and len(book.marks) == 3
    print(plain_svg(book, 64, 64))
