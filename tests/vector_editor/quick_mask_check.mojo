"""Quick Mask edits selection coverage without a color plane or a document edit."""
from moxi.pixel_brush import PixelBrush
from moxi.pixel_channel import LIMIT, MAX_CHANNEL_TILES, PixelChannel
from moxi.pixel_marquee import PixelMarquee, SUBTRACT
from moxi.pixel_quick_mask import QuickMask, CHANNEL_BYTES, MAX_STROKES


def drain(mut session: QuickMask) raises:
    while not session.advance(1):
        pass
    assert not session.busy()
    assert not session.plane.tile_count()
    assert session.retained_bytes() <= 2*CHANNEL_BYTES


def dot(mut session: QuickMask, x: Int, y: Int, add: Bool, alpha: Int = 255) raises:
    session.begin(add)
    var brush = PixelBrush.start(1,UInt32(alpha),pencil=True)
    brush.draw(session.plane,Float64(x)+0.5,Float64(y)+0.5)
    session.end()
    drain(session)


def sparse() raises:
    var q = QuickMask(PixelMarquee.all(),LIMIT,LIMIT)
    assert not q.changed() and not q.busy() and not q.retained_bytes()
    assert q.selection().active() and q.selection().coverage(0,0) == 0
    dot(q,LIMIT-1,LIMIT-1,True)
    assert q.retained_bytes() == 512
    var saved = q.selection()
    dot(q,LIMIT-1,LIMIT-1,False,128)
    assert q.selection().coverage(LIMIT-1,LIMIT-1) == 127
    assert q.retained_bytes() == 512+4096
    assert q.undo() and q.selection().coverage(LIMIT-1,LIMIT-1) == 255
    # No-op and interrupted marks preserve Redo, including interruption
    # after some tiles of a long mark have already been prepared.
    dot(q,LIMIT-1,LIMIT-1,True)
    assert q.can_redo()
    q.begin(True)
    var b = PixelBrush.start(1,255,pencil=True)
    b.draw(q.plane,1,1)
    b.draw(q.plane,192,1)
    assert not q.undo() and not q.redo()
    q.end()
    assert not q.advance(1) and not q.can_undo()
    q.cancel_stroke()
    assert not q.selection().coverage(1,1) and q.redo()
    assert q.undo() and q.undo() and not q.changed()
    dot(q,64,63,True,192)
    assert q.changed() and not q.redo()
    assert q.selection().coverage(64,63) == 192
    assert saved.coverage(LIMIT-1,LIMIT-1) == 255 and not saved.coverage(64,63)
    dot(q,64,63,False)
    assert q.selection().active() and not q.selection().channel_tiles()


def shape() raises:
    var source = PixelMarquee(13.25,6.5,119,99,True,False,3)
    source = source.combined(PixelMarquee(60,0,72,86,False,False),SUBTRACT)
    source.inverted = True
    var q = QuickMask(source,131,103)
    assert q.preparing() and not q.advance(1)
    var refused = False
    try:
        q.begin(True)
    except:
        refused = True
    assert refused
    drain(q)
    var frozen = q.selection()
    for y in range(103):
        for x in range(131):
            assert frozen.coverage(x,y) == source.coverage(x,y)
    frozen.inverted = True
    var repeat = QuickMask(frozen,131,103)
    assert not repeat.preparing()
    assert repeat.selection().coverage(66,40) == 0
    dot(repeat,66,40,True,128)
    assert repeat.selection().coverage(66,40) == 128
    assert frozen.coverage(66,40) == 0 and q.selection().coverage(66,40) == 255
    assert repeat.undo() and not repeat.changed()
    var moved = QuickMask(frozen.local(-15,-3),150,120)
    drain(moved)
    assert moved.selection().coverage(55,43) == frozen.coverage(40,40)


def rolling() raises:
    var q = QuickMask(PixelMarquee.all(),128,1)
    for x in range(MAX_STROKES+1):
        dot(q,x,0,True)
    for _ in range(MAX_STROKES):
        assert q.undo()
    assert not q.undo() and q.changed()
    assert q.selection().coverage(0,0) == 255 and q.selection().coverage(1,0) == 0
    for _ in range(MAX_STROKES):
        assert q.redo()
    assert not q.redo() and q.selection().coverage(MAX_STROKES,0) == 255


def rolling_bytes() raises:
    # Each stroke replaces a full channel of fractional tiles. The newest
    # stroke and its inverse must fit even if older undo steps are dropped.
    var w = (CHANNEL_BYTES//4096)*64
    var q = QuickMask(PixelMarquee.all(),w,1)
    for _ in range(3):
        q.begin(True)
        var b = PixelBrush.start(1,128,pencil=True)
        b.draw(q.plane,0.5,0.5)
        b.draw(q.plane,Float64(w)-0.5,0.5)
        q.end()
        drain(q)
    assert q.retained_bytes() == 2*CHANNEL_BYTES
    assert q.selection().coverage(w-1,0) == 224
    assert q.undo() and not q.undo() and q.changed()
    assert q.selection().coverage(w-1,0) == 192
    assert q.redo() and q.retained_bytes() == 2*CHANNEL_BYTES


def refused_snapshot() raises:
    # Neither default can represent two equally large halves sparsely.
    var source = PixelMarquee(0,0,524288,1048576,False,False)
    var q = QuickMask(source,LIMIT,LIMIT)
    var refused = False
    try:
        drain(q)
    except:
        refused = True
    assert refused and q.preparing() and not q.changed()
    assert not q.plane.mask.present() and source.coverage(1,1) == 255
    assert not source.coverage(LIMIT-1,1)


def over_limit() raises:
    var data = PixelChannel(LIMIT,1,False)
    for i in range(MAX_CHANNEL_TILES):
        data.add(i*64,0,1)
    var q = QuickMask(PixelMarquee.from_channel(data^,0,0),LIMIT,1)
    assert q.retained_bytes() == CHANNEL_BYTES
    dot(q,0,0,False)
    assert q.undo()
    var failed = False
    try:
        dot(q,LIMIT-1,0,True)
    except:
        failed = True
    assert failed and not q.busy() and q.can_redo()
    assert q.selection().coverage(0,0) and not q.selection().coverage(LIMIT-1,0)
    assert q.redo() and not q.selection().coverage(0,0)


def main() raises:
    sparse()
    shape()
    rolling()
    rolling_bytes()
    refused_snapshot()
    over_limit()
    print("Quick Mask snapshot, partial coverage, sparse history, cancellation and limits passed")
