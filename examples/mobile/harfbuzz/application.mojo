"""Catalog HarfBuzz shaping as an on-device inspection screen."""

from moxi.hosted_component import HostedComponent
from moxi_demo.text_shaping_inspection import HarfBuzzInspection

comptime App = HostedComponent[HarfBuzzInspection]