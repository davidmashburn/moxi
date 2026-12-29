"""Place editable copies around the painted center of the whole motif."""
from .affine import Affine, Axes, WidthPolicy
from .visibility import InkBounds

comptime GRID_LIMIT = 8
comptime MIN_GAP = -50
comptime MAX_GAP = 150


@fieldwise_init
struct Stagger(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime STRAIGHT = Self(0)
    comptime ROWS = Self(1)
    comptime COLUMNS = Self(2)


@fieldwise_init
struct GridFlip(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime NONE = Self(0)
    comptime X = Self(1)
    comptime Y = Self(2)
    comptime BOTH = Self(3)

    def next(self) -> Self:
        return Self((self.value+1) & Self.BOTH.value)


struct Grid(ImplicitlyCopyable):
    """Row-major pitch based on painted bounds. Cell zero is the original."""
    var columns: Int
    var rows: Int
    var gap_x: Int
    var gap_y: Int
    var stagger: Stagger
    var flip_rows: GridFlip
    var flip_columns: GridFlip

    def __init__(out self, columns: Int, rows: Int, gap_x: Int, gap_y: Int,
                 stagger: Stagger = Stagger.STRAIGHT,
                 flip_rows: GridFlip = GridFlip.NONE, flip_columns: GridFlip = GridFlip.NONE):
        self.columns = columns
        self.rows = rows
        self.gap_x = gap_x
        self.gap_y = gap_y
        self.stagger = stagger
        self.flip_rows = flip_rows
        self.flip_columns = flip_columns

    def total(self) -> Int:
        if (not 1 <= self.columns <= GRID_LIMIT or not 1 <= self.rows <= GRID_LIMIT
                or not Stagger.STRAIGHT.value <= self.stagger.value <= Stagger.COLUMNS.value
                or not GridFlip.NONE.value <= self.flip_rows.value <= GridFlip.BOTH.value
                or not GridFlip.NONE.value <= self.flip_columns.value <= GridFlip.BOTH.value
                or not MIN_GAP <= self.gap_x <= MAX_GAP or not MIN_GAP <= self.gap_y <= MAX_GAP):
            return 0
        return self.columns*self.rows

    def matrix(self, index: Int, box: InkBounds) raises -> Affine:
        if not 1 <= index < self.total() or not box.valid():
            raise Error("Invalid grid cell")
        var width = box.x1-box.x0
        var height = box.y1-box.y0
        # Permit a one-dimensional motif without stacking every copy on it.
        var dx = (width if width > 0 else 1.0)*Float64(100+self.gap_x)/100
        var dy = (height if height > 0 else 1.0)*Float64(100+self.gap_y)/100
        var column = index%self.columns
        var row = index//self.columns
        var tx = dx*Float64(column)
        var ty = dy*Float64(row)
        var flip = GridFlip.NONE.value
        if row%2:
            flip = self.flip_rows.value
            if self.stagger == Stagger.ROWS:
                tx += dx/2
        if column%2:
            flip ^= self.flip_columns.value
            if self.stagger == Stagger.COLUMNS:
                ty += dy/2
        if not flip:
            return Affine(0,1,0,0,WidthPolicy.KEEP,tx,ty)
        # A reflection on X never needs to subtract and re-add the Y center.
        var x = Bool(flip & GridFlip.X.value)
        var y = Bool(flip & GridFlip.Y.value)
        return Affine(0,1,(box.x0+box.x1)/2 if x else 0,(box.y0+box.y1)/2 if y else 0,
                      WidthPolicy.KEEP,tx,ty,Axes(-1.0 if x else 1.0,-1.0 if y else 1.0,0,False))
