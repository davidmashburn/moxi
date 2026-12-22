"""Package an already compiled Mojo object; never compile on import/install."""
import os
from pathlib import Path
import subprocess
import sys

here = Path(__file__).resolve().parent
sys.path.insert(0, str(here))  # PEP 517 does not guarantee the source directory is on sys.path.
from deployment import check_file, host_target, wheel_platform

target = host_target()
os.environ["MACOSX_DEPLOYMENT_TARGET"] = target

# Python.org's macOS interpreter is universal2, while this experiment's Mojo
# object and bundled runtimes are arm64 only. Apply this before setuptools reads
# Python's compiler configuration. The wheel tag is selected separately below.
os.environ["ARCHFLAGS"] = "-arch arm64"
from setuptools import Extension, setup
from setuptools.command.build_ext import build_ext
from wheel.bdist_wheel import bdist_wheel


class NativeBuildExt(build_ext):
    def build_extension(self, extension):
        for obj in extension.extra_objects:
            check_file(obj, target)
        for lib in (here / "moxi_native/.libs").glob("*.dylib"):
            check_file(lib, target, runtime=True)
        super().build_extension(extension)
        for obj in self.compiler.object_filenames(extension.sources, output_dir=self.build_temp):
            check_file(obj, target)

    def run(self):
        super().run()
        for extension in self.extensions:
            path = self.get_ext_fullpath(extension.name)
            check_file(path, target)
            architectures = subprocess.check_output(["lipo", "-archs", path], text=True).split()
            if architectures != ["arm64"]:
                raise RuntimeError("Native extension must contain only arm64: " + repr(architectures))
            # Sign the final linked bytes explicitly; do not rely on a linker or
            # universal-interpreter default to produce a valid ad hoc signature.
            subprocess.run(["codesign", "--force", "--sign", "-", path], check=True)
            subprocess.run(["codesign", "--verify", path], check=True)


class NativeWheel(bdist_wheel):
    def get_tag(self):
        python, abi, platform = super().get_tag()
        if not platform.startswith("macosx_"):
            raise RuntimeError("Native wheel requires macOS: " + platform)
        # sysconfig can describe an older build interpreter or universal2.
        return python, abi, wheel_platform(target)

inputs = here / "dist"
objects = [inputs / "render.o", inputs / "graphics.o"]
header = inputs / "moxi_graphics_sink.h"
if not all(path.is_file() for path in [header, *objects]):
    raise RuntimeError("Run build.sh first; source installation requires a build-time Mojo compiler")
setup(cmdclass={"build_ext": NativeBuildExt, "bdist_wheel": NativeWheel},
      ext_modules=[Extension("moxi_native._core", ["native/module.c"],
                            include_dirs=[str(inputs)],
                            depends=[str(path) for path in [header, *objects]],
                            extra_objects=[str(path) for path in objects],
                            libraries=["KGENCompilerRTShared"],
                            library_dirs=[str(here / "moxi_native/.libs")],
                            extra_compile_args=["-std=c11", "-Wall", "-Wextra", "-Werror"],
                            extra_link_args=["-Wl,-rpath,@loader_path/.libs", "-framework", "CoreGraphics",
                                             "-framework", "CoreText", "-framework", "CoreFoundation"])])
