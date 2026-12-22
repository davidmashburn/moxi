"""Mach-O output contracts from thin and architecture-qualified otool runs."""
import unittest
import sys
from pathlib import Path
from unittest.mock import patch

from deployment import check_minos, host_target, wheel_platform
from inspect_wheel import check_deployment, command, dylib_dependencies


class DeploymentTests(unittest.TestCase):
    def test_host_major_is_explicit_even_on_a_point_release(self):
        for host, target in [('15.7.1', '15.0'), ('27.2.1', '27.0')]:
            with self.subTest(host=host), patch('platform.mac_ver', return_value=(host, (), 'arm64')):
                self.assertEqual(host_target(), target)
                self.assertEqual(wheel_platform(target), f'macosx_{host.split(".")[0]}_0_arm64')
        with self.assertRaises(ValueError):
            wheel_platform('27.2')

    def test_macho_minimum_is_not_the_sdk_or_a_rounded_down_major(self):
        loads = '  cmd LC_BUILD_VERSION\n platform MACOS\n    minos 27.2\n      sdk 27.3\n'
        for name, target in [('render.o', '15.0'), ('render.o', '27.0'), ('_core.so', '26.0'),
                             ('runtime.dylib', '27.0')]:
            with self.subTest(name=name, target=target), self.assertRaisesRegex(RuntimeError, '27.2'):
                check_minos(name, loads, target, runtime=name.endswith('.dylib'))
        older = loads.replace('27.2', '11.0')
        self.assertEqual(check_minos('runtime', older, '27.0', runtime=True), '11.0')
        with self.assertRaises(RuntimeError):
            check_minos('stale.o', older, '27.0')
        for bad in ('', loads + loads, loads.replace('MACOS', 'IOS'), loads.replace('27.2', 'n/a')):
            with self.assertRaises(RuntimeError):
                check_minos('render.o', bad, '27.0')

    def test_filename_metadata_and_object_records_must_agree(self):
        tag = 'macosx_27_0_arm64'
        old = 'macosx_26_0_arm64'
        objects = {'graphics.o': '27.0', 'render.o': '27.0'}
        build = dict(deployment_target='27.0', object_minos=objects)
        wheel = Path(f'native-1-cp314-cp314-{tag}.whl')
        self.assertEqual(check_deployment(wheel, [tag], build), '27.0')
        for name, tags, record in [(Path(wheel.name.replace(tag, old)), [tag], build),
                                   (wheel, [old, tag], build), (wheel, [], build), (wheel, [tag], {}),
                                   (wheel, [tag], dict(build, object_minos={**objects, 'render.o': '27.2'}))]:
            with self.assertRaises(ValueError):
                check_deployment(name, tags, record)


class DependencyOutputTests(unittest.TestCase):
    def test_thin_and_architecture_qualified_headers(self):
        rows = ('\t@rpath/libKGENCompilerRTShared.dylib (compatibility version 0.0.0, current version 0.0.0)\n'
                '\t/usr/lib/libSystem.B.dylib (compatibility version 1.0.0, current version 1345.100.2)\n')
        expected = ['@rpath/libKGENCompilerRTShared.dylib', '/usr/lib/libSystem.B.dylib']
        for headers in ('/tmp/wheel/_core.so:\n',
                        '/tmp/wheel/_core.so:\n/tmp/wheel/_core.so (architecture arm64):\n'):
            with self.subTest(headers=headers):
                self.assertEqual(dylib_dependencies(headers + rows), expected)
        multiple = ('/tmp/wheel/_core.so (architecture arm64):\n' + rows +
                    '/tmp/wheel/_core.so (architecture x86_64):\n' + rows)
        self.assertEqual(dylib_dependencies(multiple), expected)

    def test_missing_or_unrecognized_rows_are_rejected(self):
        for output in ('/tmp/wheel/_core.so:\n', '/tmp/wheel/_core.so:\n\tunexpected dependency row\n'):
            with self.subTest(output=output), self.assertRaises(AssertionError):
                dylib_dependencies(output)

    def test_failed_tool_preserves_its_diagnostic(self):
        with self.assertRaisesRegex(RuntimeError, r'failed \(1\): signature diagnostic'):
            command(sys.executable, '-c',
                    'import sys; sys.stderr.write("signature diagnostic\\n"); sys.exit(1)')


if __name__ == '__main__':
    unittest.main()
