"""Benchmark-only mutable dense-grid competitor with intrusive fixed links.

A bounded configured world favors this competitor. Marks crossing >4 cells or
outside the world use a mutable overflow chain. Every hit is de-duplicated and
sorted into paint order. Broad queries fall back to an ordered bounds scan.
Not proposed as a general-purpose Studio index.
"""
from std.collections import List
from std.math import floor
from std.sys import size_of
from moxi_vector.visibility import InkBounds

comptime GRID_COLUMNS = 256
comptime GRID_ROWS = 128
comptime GRID_CELL: Float64 = 64


@fieldwise_init
struct GridLink(ImplicitlyCopyable):
    var cell: Int
    var next: Int
    var previous: Int


@fieldwise_init
struct QueryDigest(ImplicitlyCopyable, Equatable):
    var hits: Int
    var signature: UInt64
    var tested: Int

    def add(mut self, position: Int):
        self.hits += 1
        self.signature = self.signature*UInt64(1099511628211)^UInt64(position+1)


def heap_sort(mut values: List[Int]):
    # In-place O(n log n), constant scratch, no dependence on Python/std sort API.
    var n = len(values)
    for start in range(n//2-1,-1,-1):
        sift(values,start,n)
    for stop in range(n-1,0,-1):
        var temp = values[0]
        values[0] = values[stop]
        values[stop] = temp
        sift(values,0,stop)


def sift(mut values: List[Int], root: Int, stop: Int):
    var current = root
    while current*2+1<stop:
        var child = current*2+1
        if child+1<stop and values[child]<values[child+1]:
            child += 1
        if values[current]>=values[child]:
            return
        var temp = values[current]
        values[current] = values[child]
        values[child] = temp
        current = child


struct FixtureGrid(Movable):
    var boxes: List[InkBounds]
    var heads: List[Int]
    var links: List[GridLink]
    var stamps: List[UInt64]
    var stamp: UInt64
    var overflow: Int

    def __init__(out self, count: Int):
        self.boxes = List[InkBounds](length=count,fill=InkBounds.empty())
        self.heads = List[Int](length=GRID_COLUMNS*GRID_ROWS,fill=-1)
        self.links = List[GridLink](length=count*4,fill=GridLink(-1,-1,-1))
        self.stamps = List[UInt64](length=count,fill=0)
        self.stamp = 0
        self.overflow = -1

    def retained_bytes(self) -> Int:
        return (self.boxes.capacity()*size_of[InkBounds]()+self.heads.capacity()*size_of[Int]()
                +self.links.capacity()*size_of[GridLink]()+self.stamps.capacity()*size_of[UInt64]())

    def _remove(mut self, link: Int):
        var cell = self.links[link].cell
        if cell == -1:
            return
        var before = self.links[link].previous
        var after = self.links[link].next
        if before>=0:
            self.links[before].next = after
        elif cell == -2:
            self.overflow = after
        else:
            self.heads[cell] = after
        if after>=0:
            self.links[after].previous = before
        self.links[link] = GridLink(-1,-1,-1)

    def _insert(mut self, link: Int, cell: Int):
        var old = self.overflow if cell == -2 else self.heads[cell]
        self.links[link] = GridLink(cell,old,-1)
        if old>=0:
            self.links[old].previous = link
        if cell == -2:
            self.overflow = link
        else:
            self.heads[cell] = link

    def update(mut self, position: Int, box: InkBounds):
        for j in range(4):
            self._remove(position*4+j)
        self.boxes[position] = box
        if box.is_empty():
            return
        # Range checks happen before coordinate->Int conversions, including the
        # cache's enormous uncullable sentinel and arbitrary outside-world marks.
        if box.x0<0 or box.y0<0 or box.x1>=GRID_COLUMNS*GRID_CELL or box.y1>=GRID_ROWS*GRID_CELL:
            self._insert(position*4,-2)
            return
        var x0 = Int(floor(box.x0/GRID_CELL))
        var y0 = Int(floor(box.y0/GRID_CELL))
        var x1 = Int(floor(box.x1/GRID_CELL))
        var y1 = Int(floor(box.y1/GRID_CELL))
        var nx = x1-x0+1
        var ny = y1-y0+1
        if nx>4 or ny>4//nx:
            self._insert(position*4,-2)
            return
        var link = position*4
        for y in range(y0,y1+1):
            for x in range(x0,x1+1):
                self._insert(link,y*GRID_COLUMNS+x)
                link += 1

    def _consider(mut self, position: Int, view: InkBounds, mut values: List[Int], mut tested: Int):
        if self.stamps[position] == self.stamp:
            return
        self.stamps[position] = self.stamp
        tested += 1
        if self.boxes[position].overlaps(view):
            values.append(position)

    def query(mut self, view: InkBounds) -> QueryDigest:
        var x0 = Int(floor(max(0.0,min(Float64(GRID_COLUMNS-1),view.x0/GRID_CELL))))
        var y0 = Int(floor(max(0.0,min(Float64(GRID_ROWS-1),view.y0/GRID_CELL))))
        var x1 = Int(floor(max(0.0,min(Float64(GRID_COLUMNS-1),view.x1/GRID_CELL))))
        var y1 = Int(floor(max(0.0,min(Float64(GRID_ROWS-1),view.y1/GRID_CELL))))
        var result = QueryDigest(0,0,0)
        if (x1-x0+1)*(y1-y0+1)>256:
            for i in range(len(self.boxes)):
                result.tested += 1
                if self.boxes[i].overlaps(view):
                    result.add(i)
            return result
        self.stamp += 1
        if self.stamp == 0:
            for i in range(len(self.stamps)):
                self.stamps[i] = 0
            self.stamp = 1
        var values = List[Int]()
        for y in range(y0,y1+1):
            for x in range(x0,x1+1):
                var link = self.heads[y*GRID_COLUMNS+x]
                while link>=0:
                    self._consider(link//4,view,values,result.tested)
                    link = self.links[link].next
        var link = self.overflow
        while link>=0:
            self._consider(link//4,view,values,result.tested)
            link = self.links[link].next
        heap_sort(values)
        for position in values:
            result.add(position)
        return result
