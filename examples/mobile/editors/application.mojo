"""Catalog Editors lesson via the shared authoring host."""

from moxi.authoring import HandlerHost
from moxi.hosted_component import HostedComponentFrom
from moxi.palette import light_tokens
from moxi.style import Theme
from moxi_demo.authoring_examples.editors import Workspace as EditorWorkspace

comptime App = HostedComponentFrom[HandlerHost[EditorWorkspace], make_editors]


def make_editors() -> HandlerHost[EditorWorkspace]:
    return HandlerHost(EditorWorkspace(), theme=Theme(light_tokens()))