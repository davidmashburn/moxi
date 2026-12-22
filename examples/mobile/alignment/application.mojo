"""Catalog Alignment demo via the shared component host."""

from moxi.hosted_component import HostedComponent
from moxi.alignment import AlignmentState

comptime App = HostedComponent[AlignmentState]