"""Catalog Workspace lesson via the shared authoring host."""

from moxi.authoring import HandlerHost
from moxi.hosted_component import HostedComponentFrom
from moxi.palette import light_tokens
from moxi.style import Theme
from moxi_demo.authoring_examples.workspace import Workspace

comptime App = HostedComponentFrom[HandlerHost[Workspace], make_workspace]


def make_workspace() -> HandlerHost[Workspace]:
    return HandlerHost(Workspace(), theme=Theme(light_tokens()))