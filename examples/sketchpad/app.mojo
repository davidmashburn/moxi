from moxi.macos import MacOSWindow
from host import Host


def main() raises:
    var window = MacOSWindow()
    var host = Host(window)
    host.render(window)
    while window.is_open():
        host.drain(window)
        window.wait_for_work(1.0 / 60)
    window.close()
