"""Independent stdlib/Mach-O inspection; does not import the extension."""
import hashlib
import ast
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile

from deployment import check_minos, wheel_platform


def command(*args):
    result = subprocess.run(args, text=True, capture_output=True)
    if result.returncode:
        raise RuntimeError(f'{args[0]} failed ({result.returncode}): ' +
                           (result.stderr.strip() or result.stdout.strip()))
    return result.stdout


def dylib_dependencies(linked: str) -> list[str]:
    """Read dependency rows, allowing otool's per-architecture header lines."""
    dependencies = []
    for line in linked.splitlines():
        line = line.strip()
        if ' (compatibility version ' in line:
            dependencies.append(line.split(' (compatibility version ', 1)[0])
        elif line and not line.endswith(':'):
            raise AssertionError('Unexpected otool dependency output: ' + line)
    assert dependencies, 'No Mach-O dependency rows reported'
    return list(dict.fromkeys(dependencies))


def check_deployment(wheel, platform_tags, build):
    # Objects are intentionally absent from the wheel. Compare their build
    # record with both installer-facing tags, then inspect the shipped bytes.
    target = build.get('deployment_target')
    if not target:
        raise ValueError('Missing deployment target; rebuild the native objects')
    expected = wheel_platform(target)
    if wheel.stem.split('-')[-1] != expected or set(platform_tags) != {expected}:
        raise ValueError(f'Wheel filename and metadata must both target {expected}')
    if build.get('object_minos') != {'render.o': target, 'graphics.o': target}:
        raise ValueError(f'Precompiled object minimums must match macOS {target}')
    return target


def inspect(wheel: Path) -> dict:
    with tempfile.TemporaryDirectory(prefix='moxi-e04-inspect-') as temporary:
        root = Path(temporary)
        with zipfile.ZipFile(wheel) as archive:
            names = archive.namelist()
            assert not any(n.endswith(('.mojo', '.o', '.a')) or '/bin/' in n for n in names)
            archive.extractall(root)
            metadata = archive.read(next(n for n in names if n.endswith('.dist-info/METADATA'))).decode()
            tags = archive.read(next(n for n in names if n.endswith('.dist-info/WHEEL'))).decode()
            platform_tags = [line.removeprefix('Tag: ').split('-')[-1]
                             for line in tags.splitlines() if line.startswith('Tag: ')]
            build_module = ast.parse(archive.read('moxi_native/_build.py').decode())
            build = ast.literal_eval(build_module.body[0].value)
            target = check_deployment(wheel, platform_tags, build)
            notices = build['runtime_notices']
            assert {'LICENSE', 'Third-Party-Notices'} <= notices.keys(), 'Missing installed runtime notices'
            for name, digest in notices.items():
                data = archive.read('moxi_native/runtime-notices/' + name)
                assert data and hashlib.sha256(data).hexdigest() == digest, 'Runtime notice changed: ' + name
        binaries = {}
        core = list(root.rglob('_core*.so'))
        assert len(core) == 1
        libs = list((core[0].parent / '.libs').glob('*.dylib'))
        assert len(libs) == 3
        for path in core + libs:
            architectures = command('lipo', '-archs', str(path)).split()
            assert architectures == ['arm64'], (path.name, architectures)
            linked = command('otool', '-L', str(path))
            loads = command('otool', '-l', str(path))
            dependencies = dylib_dependencies(linked)
            rpaths = []
            lines = loads.splitlines()
            for index, line in enumerate(lines):
                if line.strip() == 'cmd LC_RPATH':
                    rpaths.append(lines[index + 2].strip().split(' (offset')[0].removeprefix('path '))
            for dependency in dependencies:
                if dependency.startswith(('/usr/lib/', '/System/Library/')):
                    continue
                if dependency.startswith('@loader_path/'):
                    resolved = path.parent / dependency.removeprefix('@loader_path/')
                elif dependency.startswith('@rpath/'):
                    # Dylib's first entry is its install ID, not a dependency.
                    resolved = core[0].parent / '.libs' / dependency.removeprefix('@rpath/')
                else:
                    raise AssertionError(f'external non-system dependency: {dependency}')
                assert resolved.is_file(), dependency
            assert all(rpath == '@loader_path/.libs' for rpath in rpaths), rpaths
            command('codesign', '--verify', str(path))
            version = command('vtool', '-show-build', str(path)).replace(str(path), path.name)
            minimum = check_minos(path.name, version, target, runtime=path in libs)
            binaries[str(path.relative_to(root))] = dict(
                sha256=hashlib.sha256(path.read_bytes()).hexdigest(), dependencies=dependencies,
                rpaths=rpaths, architectures=architectures,
                file=command('file', str(path)).strip().replace(str(path), path.name),
                build_version=version, minos=minimum)
        return dict(wheel=wheel.name, sha256=hashlib.sha256(wheel.read_bytes()).hexdigest(),
                    bytes=wheel.stat().st_size, members=names, metadata=metadata, tags=tags,
                    deployment_target=target, object_minos=build['object_minos'],
                    binaries=binaries, dependency_check='PASS: bundled or system only',
                    runtime_license=build['runtime_license'], runtime_notices=notices,
                    compiler_in_wheel=False, abi3=False,
                    production_gate='OPEN: proprietary runtime redistribution unreviewed; tested CPython/macOS/arm64 pairs only; bounded render coverage')

if __name__ == '__main__':
    print(json.dumps(inspect(Path(sys.argv[1])), indent=2))
