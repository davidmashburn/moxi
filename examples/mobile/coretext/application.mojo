"""Catalog CoreText shaping as an on-device inspection screen."""

from moxi.hosted_component import HostedComponent
from moxi_demo.text_shaping_inspection import CoreTextInspection

comptime App = HostedComponent[CoreTextInspection]