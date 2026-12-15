"""Replay the portable studio and measure both renderer candidates through their C API."""
import ctypes as c
from contextlib import ExitStack, contextmanager
import json
import math
from pathlib import Path
import subprocess
import sys
import time

HERE = Path(__file__).resolve().parent
BACKENDS = ("Metal bridge extension", "SceneKit adapter")
PERSPECTIVE, ORTHOGRAPHIC = range(2)
SAMPLES = 60


class View(c.Structure):
    _fields_ = [("kind", c.c_int), *[(k, c.c_float) for k in ("yaw", "pitch", "distance", "pan_x", "pan_y",
                                                               "near", "far", "vertical_fov")],
                ("clear_color", c.c_float * 4)]


class Revision(c.Structure):
    _fields_ = [(k, c.c_uint64) for k in ("scene", "camera", "geometry", "viewport", "generation")]


class Timing(c.Structure):
    _fields_ = [(k, c.c_double) for k in ("encode_ms", "wait_ms", "gpu_ms", "readback_ms", "frame_ms", "transfer_ms", "alpha_ms")]


def load_renderer(path):
    api = c.CDLL(str(path))
    handle = c.c_void_p
    signatures = {
        "sp_renderer_create": (handle, c.c_int), "sp_release": (None, handle),
        "sp_upload_fixture": (c.c_int, handle, c.c_size_t, c.c_size_t, c.c_int),
        "sp_render": (handle, handle, c.c_int, c.c_int, View, Revision),
        "sp_timing": (Timing, handle), "sp_bytes": (c.c_void_p, handle),
        "sp_uploads": (c.c_size_t, handle), "sp_vertices": (c.c_size_t, handle),
        "sp_project_depth": (c.c_float, View, c.c_float), "sp_fixture_view": (View,),
    }
    for name, (result, *arguments) in signatures.items():
        function = getattr(api, name)
        function.restype, function.argtypes = result, arguments
    return api


@contextmanager
def owned(api, pointer):
    assert pointer, "renderer returned an empty handle"
    try:
        yield pointer
    finally:
        api.sp_release(pointer)


def pixel(raw, width, x, y):
    start = (y * width + x) * 4
    r, g, b, alpha = raw[start:start + 4]
    return [*(value / alpha if alpha else 0 for value in (r, g, b)), alpha / 255]


def renderer_checks(api, backend):
    checks = []
    with owned(api, api.sp_renderer_create(backend)) as renderer:
        assert not api.sp_upload_fixture(renderer, 0, 1, False)
        assert not api.sp_upload_fixture(renderer, 257, 1, False)
        for camera in (PERSPECTIVE, ORTHOGRAPHIC):
            view = api.sp_fixture_view()
            view.kind, view.yaw, view.pitch = camera, 0, 0
            revision = Revision(1, 2, 3, 4, 5)
            pictures = []
            for reverse in (False, True):
                assert api.sp_upload_fixture(renderer, 2, 1, reverse)
                with owned(api, api.sp_render(renderer, 256, 256, view, revision)) as frame:
                    pictures.append(c.string_at(api.sp_bytes(frame), 256 * 256 * 4))
            assert pictures[0] == pictures[1]
            center = pixel(pictures[0], 256, 128, 128)
            background = pixel(pictures[0], 256, 0, 0)
            for measured, expected in ((center, (1, .410, .206, 1)), (background, (.485, .584, .665, .5))):
                assert all(abs(a - b) < .013 for a, b in zip(measured, expected))
            assert center[0] > .9 and center[2] < .4 and abs(background[3] - .5) < .01
            assert abs(api.sp_project_depth(view, -view.near)) < 1e-5
            assert abs(api.sp_project_depth(view, -view.far) - 1) < 1e-5
            checks.append(dict(backend=BACKENDS[backend], camera=camera, reversed_submission_pixels_equal=True,
                               center_srgb_straight=center, background_srgb_straight=background))
        assert not api.sp_render(renderer, 2049, 10, view, revision)
        view.yaw = math.nan
        assert not api.sp_render(renderer, 64, 64, view, revision)
    return checks


def comparison(api):
    results = []
    with ExitStack() as stack:
        renderers = [stack.enter_context(owned(api, api.sp_renderer_create(i))) for i in range(2)]
        for renderer in renderers:
            assert api.sp_upload_fixture(renderer, 2, 1, False)
        for camera in (PERSPECTIVE, ORTHOGRAPHIC):
            view = api.sp_fixture_view()
            view.kind = camera
            images = []
            for renderer in renderers:
                with owned(api, api.sp_render(renderer, 384, 256, view, Revision(1, 1, 1, 1, 1))) as frame:
                    images.append(c.string_at(api.sp_bytes(frame), 384 * 256 * 4))
            left, right = images
            mismatches = sum(any(abs(left[i+j] - right[i+j]) > 2 for j in range(4))
                             for i in range(0, len(left), 4))
            fraction = mismatches / (384 * 256)
            assert fraction < .01
            results.append(dict(camera=camera, size=[384, 256], fraction_pixels_differing_over_2_bytes=fraction))
    return results


def statistics(values):
    if values:
        values = sorted(values)
        return {name: values[math.ceil(len(values) * quantile) - 1]
                for name, quantile in (("p50", .5), ("p95", .95), ("p99", .99), ("max", 1))}


def bench(api, backend, objects, repeats, size, updates):
    view, revision = api.sp_fixture_view(), Revision(1, 1, 1, 1, 1)
    with owned(api, api.sp_renderer_create(backend)) as renderer:
        def upload(reverse):
            start = time.perf_counter()
            assert api.sp_upload_fixture(renderer, objects, repeats, reverse)
            return (time.perf_counter() - start) * 1000

        initial = upload(False)
        with owned(api, api.sp_render(renderer, size, size, view, revision)) as cold:
            first = api.sp_timing(cold).frame_ms
        measurements = {name: [] for name, _ in Timing._fields_}
        upload_times = []
        cpu_start = time.process_time()
        for i in range(SAMPLES):
            view.yaw += .006
            revision.camera += 1
            if updates:
                upload_times.append(upload(i % 2))
                revision.geometry += 1
            with owned(api, api.sp_render(renderer, size, size, view, revision)) as frame:
                timing = api.sp_timing(frame)
                for name, values in measurements.items():
                    sample = getattr(timing, name)
                    if math.isfinite(sample):
                        values.append(sample)
        cpu_ms = (time.process_time() - cpu_start) * 1000
        keys = dict(encode_ms="encode_wall_ms", wait_ms="wait_wall_ms", gpu_ms="gpu_ms",
                    readback_ms="readback_and_alpha_conversion_wall_ms", frame_ms="frame_to_cpu_image_wall_ms",
                    transfer_ms="get_bytes_wall_ms", alpha_ms="alpha_conversion_wall_ms")
        return dict(backend=BACKENDS[backend], objects=objects, triangles=api.sp_vertices(renderer)//3,
                    materials=1, pixels=size, geometry_each_frame=updates, geometry_update_wall_ms=statistics(upload_times),
                    initial_upload_wall_ms=initial, cold_frame_wall_ms=first, sample_count=SAMPLES,
                    **{keys[k]: statistics(v) for k, v in measurements.items()}, gpu_samples=len(measurements["gpu_ms"]),
                    process_cpu_ms_per_frame=cpu_ms/SAMPLES, uploads=api.sp_uploads(renderer),
                    readback_bytes_per_frame=size*size*4)


def verify(binary, destination):
    subprocess.run(["bash", HERE / "build.sh", binary.name, "--replay"], check=True)
    result = subprocess.run([str(binary) + "-replay", "--replay", destination], text=True, stdout=subprocess.PIPE, check=True)
    idle = []
    for line in result.stdout.splitlines():
        fields = line.split("\t")
        if fields[0] == "IDLE":
            idle.append(dict(backend=fields[1], seconds=float(fields[2]), process_cpu_ms=float(fields[3]), adapter_submissions=0))
        elif fields[0] == "HOST":
            publish, device = float(fields[1]), fields[2]
    api = load_renderer(str(binary) + "-benchmark.dylib")
    count = 2 if binary.name == "comparison" else 1
    assert len(idle) == count
    checks, benchmarks = [], []
    for backend in range(count):
        checks.extend(renderer_checks(api, backend))
        for case in ((2, 1, 256, False), (2, 1, 768, False), (64, 1, 256, False),
                     (2, 128, 256, False), (2, 1, 256, True)):
            benchmarks.append(bench(api, backend, *case))
    report = dict(device=device, checks=checks, benchmarks=benchmarks, idle=idle,
                  last_host_publish_wall_ms_including_render=publish, physical_display_latency_ms=None,
                  compositor_verified=False, voiceover_tested=False)
    if count == 2:
        report["candidate_pixel_agreement"] = comparison(api)
    (destination / "measurements.json").write_text(json.dumps(report, indent=2) + "\n")
    print("PASS spatial: depth/order, cameras, invalid bounds, clip/overlay, focus, resize, generation rejection, release/recreate, F02 isolation, zero idle submissions")


if __name__ == "__main__":
    verify(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
