"""Canonical authoring Counter lesson (standalone org.moxi.counter unchanged)."""

from moxi.authoring import HandlerHost
from moxi.hosted_component import HostedComponentFrom
from moxi.palette import light_tokens
from moxi.style import Theme
from moxi_demo.authoring_examples.counter import Counter


comptime App = HostedComponentFrom[HandlerHost[Counter], make_authoring_counter]


def make_authoring_counter() -> HandlerHost[Counter]:
    return HandlerHost(Counter(), theme=Theme(light_tokens()))