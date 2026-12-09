import ctypes
import os
import pathlib
import statistics
import sys
import time

library = pathlib.Path(sys.argv[1]).resolve()
source, output = os.fsencode(sys.argv[2]), os.fsencode(sys.argv[3])
mode = int(sys.argv[4]) if len(sys.argv) > 4 else 3
runs = int(sys.argv[5]) if len(sys.argv) > 5 else 3
directory = os.add_dll_directory(str(library.parent)) if os.name == "nt" else None
native = ctypes.CDLL(str(library))
native.glitch_upscale.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint64, ctypes.c_int, ctypes.c_char_p]
native.glitch_upscale.restype = ctypes.c_int
native.glitch_upscale_cancel.restype = ctypes.c_uint64
native.glitch_upscale_shutdown.restype = None

times = []
try:
    for run in range(runs):
        generation = native.glitch_upscale_cancel()
        start = time.perf_counter()
        status = native.glitch_upscale(source, output, generation, mode, os.fsencode(pathlib.Path(__file__).resolve().parents[1] / "rust/models_glitch"))
        elapsed = time.perf_counter() - start
        print(f"run {run}: status={status} {elapsed:.3f}s", flush=True)
        if status != 1:
            sys.exit(1)
        times.append(elapsed)
finally:
    native.glitch_upscale_shutdown()
if len(times) > 1:
    warm = times[1:]
    print(f"first {times[0]:.3f}s, warm median {statistics.median(warm):.3f}s, warm min {min(warm):.3f}s")
