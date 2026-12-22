"""Catalog editable component via the scene host (no live reload ABI on iOS)."""

from moxi.hosted_component import HostedSceneComponent
from moxi_demo.editable_catalog import EditableHostedDemo

comptime App = HostedSceneComponent[EditableHostedDemo]