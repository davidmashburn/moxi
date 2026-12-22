"""Run the portable Counter's input path with the count held by the Android host."""
from application import App
from moxi.app_host import ACTION


@export
def moxi_mobile_action(value: Int32, target: Int32) abi("C") -> Int32:
    var app = App()
    app.model.counter.count = Int(value)
    app.input(ACTION, target, 0, 0)
    return Int32(app.model.counter.count)
