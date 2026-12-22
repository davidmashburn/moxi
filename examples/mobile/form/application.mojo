"""Run the shared authored Form on the portable host."""

from moxi.authoring import HandlerHost
from moxi.hosted_component import HostedComponentFrom
from moxi_demo.authoring_examples.form import Form, make_form

comptime App = HostedComponentFrom[HandlerHost[Form], make_form]
