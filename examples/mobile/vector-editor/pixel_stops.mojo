"""Interior colors for the pixel gradient tool, in the original handle order."""
from moxi.pixel_gradient import GradientStop, MAX_INNER_STOPS


struct StopEditor(ImplicitlyCopyable):
    var expanded: Bool
    var count: Int
    var selected: Int
    var positions: SIMD[DType.uint8,MAX_INNER_STOPS]
    var colors: SIMD[DType.uint32,MAX_INNER_STOPS]
    var opacity: SIMD[DType.uint8,MAX_INNER_STOPS]

    def __init__(out self):
        self.expanded = False
        self.count = 0
        self.selected = 0
        self.positions = 0
        self.colors = 0
        self.opacity = 0

    def at(self, i: Int) -> Int:
        if i < 0:
            return 0
        if i >= self.count:
            return 100
        return Int(self.positions[i])

    def add(mut self, color: UInt32):
        if self.count == MAX_INNER_STOPS:
            return
        # Split immediately after the active stop. If that gap is one
        # percent wide, split the largest available interval instead.
        var slot = self.selected+1 if self.count else 0
        if self.at(slot)-self.at(slot-1) < 2:
            for i in range(self.count+1):
                if self.at(i)-self.at(i-1) > self.at(slot)-self.at(slot-1):
                    slot = i
        var position = (self.at(slot)+self.at(slot-1))//2
        for i in range(self.count,slot,-1):
            self.positions[i] = self.positions[i-1]
            self.colors[i] = self.colors[i-1]
            self.opacity[i] = self.opacity[i-1]
        self.selected = slot
        self.count += 1
        self.positions[slot] = UInt8(position)
        self.colors[slot] = color
        self.opacity[slot] = 100

    def remove(mut self):
        if not self.count:
            return
        self.count -= 1
        for i in range(self.selected,self.count):
            self.positions[i] = self.positions[i+1]
            self.colors[i] = self.colors[i+1]
            self.opacity[i] = self.opacity[i+1]
        self.selected = min(self.selected,max(0,self.count-1))

    def move(mut self, percent: Int):
        if self.count:
            var low = self.at(self.selected-1)+1
            var high = self.at(self.selected+1)-1
            self.positions[self.selected] = UInt8(min(high,max(low,percent)))

    def stops(self, reverse: Bool, alpha: Int) -> List[GradientStop]:
        var result = List[GradientStop](capacity=self.count)
        for j in range(self.count):
            var i = self.count-1-j if reverse else j
            var position = 100-self.at(i) if reverse else self.at(i)
            var a = UInt32((alpha*Int(self.opacity[i])+50)//100)
            result.append(GradientStop(position,(self.colors[i] & 0xFFFFFF00) | a))
        return result^
