"""Check fade controls independently of pointer and brush scheduling."""
from moxi.pixel_fade import BrushFade, OFF, SIZE, OPACITY, BOTH, ONCE, REPEAT, TRIANGLE, MAX_LENGTH


def main() raises:
    var default = BrushFade()
    assert default.valid() and not default.active()
    for bad in [BrushFade(-1),BrushFade(BOTH+1),BrushFade(SIZE,0),
                BrushFade(OFF,MAX_LENGTH+1),BrushFade(SIZE,1,-1),BrushFade(BOTH,1,TRIANGLE+1)]:
        assert not bad.valid()
    for length in [1,3,128,511,MAX_LENGTH]:
        for target in [OFF,OPACITY,SIZE,BOTH]:
            for mode in [ONCE,REPEAT,TRIANGLE]:
                for reverse in range(2):
                    var fade = BrushFade(target,length,mode,Bool(reverse))
                    assert fade.valid() and fade.active() == (target != OFF)
                    for step in range(81):
                        var x = Float64(step*length)/8
                        var n = min(step,8)
                        if mode == REPEAT:
                            n = step%8
                        elif mode == TRIANGLE:
                            n = 8-abs(8-step%16)
                        if reverse:
                            n = 8-n
                        var size,alpha = fade.apply(x,.75,252)
                        assert size == (.75*Float64(n)/8 if target in [SIZE,BOTH] else .75)
                        assert Int(alpha) == ((252*n+4)//8 if target in [OPACITY,BOTH] else 252)
                        var _,zero = fade.apply(x,1,0)
                        assert not zero
    var loop = BrushFade(OPACITY,3,REPEAT)
    assert loop.fraction(6-1e-9) == 0
    assert loop.fraction(6-1e-6) > .99
    var once = BrushFade(BOTH,1,ONCE,True)
    assert once.fraction(1e10) == 0
    print("Fade ranges, direction, pressure products, repeats, triangle turns and reset rounding passed")
