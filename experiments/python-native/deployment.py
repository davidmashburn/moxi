"""Build and inspection policy for host-local arm64 wheels (stdlib only)."""
import platform
import re
import subprocess


def host_target():
    # pip advertises only major.0 macOS tags on Apple Silicon. Compile for
    # that target explicitly, never round down the minos of an existing object.
    major = int(platform.mac_ver()[0].split('.')[0])
    if major < 15:
        raise RuntimeError('The experimental build requires macOS 15 or later')
    return f'{major}.0'


def wheel_platform(target):
    if not re.fullmatch(r'[1-9]\d+\.0', target):
        raise ValueError(f'Expected a major.0 macOS deployment target, got {target}')
    return f'macosx_{target.replace(".", "_")}_arm64'


def check_minos(name, loads, target, *, runtime=False):
    """Require a single macOS slice. Prebuilt runtimes may target earlier OSes."""
    def version(value):
        parts = tuple(map(int, value.split('.')))
        return parts + (0,) * (3 - len(parts))

    platforms = re.findall(r'^\s*platform\s+(\S+)', loads, re.M)
    minima = re.findall(r'^\s*minos\s+(\S+)', loads, re.M)
    if platforms != ['MACOS'] or len(minima) != 1 or not re.fullmatch(r'\d+\.\d+(?:\.\d+)?', minima[0]):
        raise RuntimeError(f'{name}: expected one macOS LC_BUILD_VERSION')
    minimum = minima[0]
    if version(minimum) > version(target) or (not runtime and version(minimum) != version(target)):
        raise RuntimeError(f'{name}: macOS minos {minimum} conflicts with target {target}')
    return minimum


def check_file(path, target, *, runtime=False):
    loads = subprocess.check_output(['vtool', '-show-build', str(path)], text=True)
    return check_minos(str(path), loads, target, runtime=runtime)


if __name__ == '__main__':
    print(wheel_platform(host_target()))
