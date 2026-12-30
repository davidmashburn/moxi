"""Progressive 8-bit Huffman JPEG scans (ITU-T T.81, Annex G).

Rows follow frame MCU order, including edge padding. Within one MCU the
blocks are Y in row order followed by Cb and Cr. Store signed, quantized
coefficients in spectral order until every scan and the end marker pass.
"""
from .image_stream import ImageSource
from .jpeg_entropy import Entropy
from .jpeg_header import Frame, RESTART

comptime _BLOCK = 64
comptime _MAX_COEFFICIENT_BYTES = 64*1024*1024
comptime _UNSEEN = -1


def _dc[R: ImageSource](mut bits: Entropy[R], frame: Frame, c: Int, mut row: List[Int16],
                        offset: Int, mut previous: List[Int]) raises:
    if frame.high:
        # DC approximation uses arithmetic right shift, even for negatives.
        row[offset] |= Int16(bits.read(1) << frame.low)
        return
    var size = bits.symbol(frame.tables[frame.dc[c]])
    previous[c] += bits.signed(size)
    var value = previous[c] << frame.low
    if not -1024 <= value <= 1023:
        raise Error("Progressive JPEG DC coefficient out of range")
    row[offset] = Int16(value)


def _ac[R: ImageSource](mut bits: Entropy[R], frame: Frame, c: Int, mut row: List[Int16],
                        offset: Int, mut eob: Int) raises:
    var pos = offset+frame.first
    var end = offset+frame.last+1
    var delta = 1 << frame.low
    while pos < end and not eob:
        var symbol = bits.symbol(frame.tables[frame.ac[c]])
        var zeros = symbol >> 4
        var n = symbol & 15
        if not n and zeros != 15:
            # This run includes the current block, even on refinement scans.
            eob = (1 << zeros)+bits.read(zeros)
            break
        if not frame.high:
            pos += zeros
            if pos >= end:
                raise Error("JPEG spectral run outside band")
            if n:
                var value = bits.signed(n)*delta
                if not -1023 <= value <= 1023:
                    raise Error("JPEG AC coefficient out of range")
                row[pos] = Int16(value)
            pos += 1
            continue

        # A refinement symbol introduces at most one new coefficient. Count
        # only zero entries. Read its sign before correcting old entries.
        if n > 1:
            raise Error("Invalid JPEG refinement symbol")
        var added = 0
        if n:
            added = delta if bits.read(1) else -delta
            if delta > 1023:
                raise Error("JPEG AC coefficient out of range")
        while True:
            if pos >= end:
                raise Error("JPEG refinement run outside band")
            var old = Int(row[pos])
            pos += 1
            if old:
                if bits.read(1):
                    row[pos-1] = Int16(old+delta if old > 0 else old-delta)
            elif zeros:
                zeros -= 1
            else:
                # ZRL consumes a sixteenth zero without inserting a value.
                row[pos-1] = Int16(added)
                break
    if eob:
        if frame.high:
            for i in range(pos,end):
                var old = Int(row[i])
                if old and bits.read(1):
                    row[i] = Int16(old+delta if old > 0 else old-delta)
        eob -= 1


struct Coefficients(Movable):
    var across: Int
    var stride: Int
    var rows: List[List[Int16]]
    var _approximation: List[Int]

    def __init__(out self, frame: Frame, budget: Int) raises:
        self.across = (frame.width+8*frame.horizontal-1)//(8*frame.horizontal)
        var down = (frame.height+8*frame.vertical-1)//(8*frame.vertical)
        self.stride = _BLOCK*(frame.horizontal*frame.vertical+frame.components-1)
        var length = self.across*self.stride
        if 2*length*down > min(budget,_MAX_COEFFICIENT_BYTES):
            raise Error("JPEG coefficients exceed scratch limit")
        self.rows = List[List[Int16]](capacity=down)
        for _ in range(down):
            self.rows.append(List[Int16](length=length,fill=0))
        self._approximation = List[Int](length=_BLOCK*frame.components,fill=_UNSEEN)

    def _band(mut self, frame: Frame) raises:
        for c in frame.channels:
            if frame.first and self._approximation[c*_BLOCK] == _UNSEEN:
                raise Error("JPEG AC scan before DC")
            for i in range(frame.first,frame.last+1):
                var k = c*_BLOCK+i
                if self._approximation[k] != (frame.high if frame.high else _UNSEEN):
                    raise Error("Inconsistent JPEG scan progression")
                self._approximation[k] = frame.low

    def _scan[R: ImageSource](mut self, mut bits: Entropy[R], frame: Frame) raises:
        self._band(frame)
        var previous = List[Int](length=frame.components,fill=0)
        var restart = 0
        var countdown = frame.interval
        var eob = 0
        # Noninterleaved scans visit individual blocks without MCU padding.
        var single = len(frame.channels) == 1
        var first = frame.channels[0]
        var h = frame.horizontal if single and not first else 1
        var v = frame.vertical if single and not first else 1
        var w = 8*frame.horizontal//h
        var height = 8*frame.vertical//v
        var y_blocks = frame.horizontal*frame.vertical
        for y in range((frame.height+height-1)//height):
            ref row = self.rows[y//v]
            for x in range((frame.width+w-1)//w):
                if frame.interval:
                    if not countdown:
                        if eob:
                            raise Error("JPEG end run crosses restart")
                        bits.boundary(RESTART+restart)
                        restart = (restart+1)%8
                        for c in range(frame.components):
                            previous[c] = 0
                        countdown = frame.interval
                    countdown -= 1
                var start = (x//h)*self.stride
                for c in frame.channels:
                    var at = (y%v)*h+x%h if not c else y_blocks+c-1
                    var count = y_blocks if not single and not c else 1
                    for i in range(count):
                        var offset = start+(at+i)*_BLOCK
                        if frame.first:
                            _ac(bits,frame,c,row,offset,eob)
                        else:
                            _dc(bits,frame,c,row,offset,previous)
        if eob:
            raise Error("JPEG end run exceeds scan")
        bits.align()

    def read[R: ImageSource](mut self, mut bits: Entropy[R], mut frame: Frame, budget: Int) raises:
        while True:
            self._scan(bits,frame)
            if not frame.next_scan(bits.input,budget):
                break
        for c in range(frame.components):
            if self._approximation[c*_BLOCK] == _UNSEEN:
                raise Error("Missing JPEG DC scan")
        if not bits.input.at_end():
            raise Error("Data after JPEG end marker")
