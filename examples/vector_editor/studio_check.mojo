from moxi_vector.ink import InkSample
from moxi_vector.studio import Studio, plain_svg


def main() raises:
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
