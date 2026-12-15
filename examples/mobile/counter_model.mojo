"""Counter state has no dependency on presentation or native widgets."""
from moxi_demo.authoring_examples.counter import Counter

comptime COUNTER_INCREMENT = 201
comptime COUNTER_RESET = 202


struct CounterModel(ImplicitlyCopyable):
    var counter: Counter

    def __init__(out self):
        self.counter = Counter()

    def action(mut self, id: Int32):
        if id == COUNTER_INCREMENT:
            self.counter.increment()
        elif id == COUNTER_RESET:
            self.counter = Counter()
