"""Catalog Shared document lesson via the shared authoring host."""

from moxi.authoring import HandlerHost
from moxi.hosted_component import HostedComponentFrom
from moxi.palette import light_tokens
from moxi.style import Theme
from moxi_demo.authoring_examples.shared import Desk

comptime App = HostedComponentFrom[HandlerHost[Desk], make_shared_desk]


def make_shared_desk() -> HandlerHost[Desk]:
    return HandlerHost(Desk(), theme=Theme(light_tokens()))