import ctypes
import os
import pathlib
import struct
import sys
import tempfile
import zlib

library = pathlib.Path(sys.argv[1]).resolve()
directory = os.add_dll_directory(str(library.parent)) if os.name == "nt" else None
bundled = library.parent / "vulkan-1.dll"
bundled_loader = None
if os.name == "nt" and bundled.exists():
    bundled_loader = ctypes.WinDLL(str(bundled))
    os.environ["NCNN_VULKAN_DRIVER"] = str(bundled)
    print(f"Bundled Vulkan loader present: {bundled}", flush=True)
native = ctypes.CDLL(str(library))
native.glitch_upscale.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint64, ctypes.c_int, ctypes.c_char_p]
native.glitch_upscale.restype = ctypes.c_int
native.glitch_upscale_cancel.restype = ctypes.c_uint64
native.glitch_upscale_shutdown.restype = None


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))


def dimensions(data):
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return struct.unpack(">II", data[16:24])
    assert data[:2] == b"\xff\xd8", data[:4]
    i = 2
    while i + 4 <= len(data):
        assert data[i] == 0xFF, (i, data[i])
        marker = data[i + 1]
        length = struct.unpack(">H", data[i + 2:i + 4])[0]
        if 0xC0 <= marker <= 0xCF and marker not in (0xC4, 0xC8, 0xCC):
            height, width = struct.unpack(">HH", data[i + 5:i + 9])
            return width, height
        i += 2 + length
    raise AssertionError("no SOF marker")


with tempfile.TemporaryDirectory() as temporary:
    source = pathlib.Path(temporary) / "input.png"
    output = pathlib.Path(temporary) / "output.png"
    width, height = 259, 145
    pixels = b"".join(b"\0" + bytes([255 if y % 8 else 0]) * (width * 3) for y in range(height))
    source.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
                       + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b""))
    try:
        for mode in (1, 2, 3, 4, 8, 3):
            if output.exists():
                output.unlink()
            status = native.glitch_upscale(os.fsencode(source), os.fsencode(output), native.glitch_upscale_cancel(), mode, os.fsencode(pathlib.Path(__file__).resolve().parents[1] / "rust/models_glitch"))
            assert status == 1, f"model {mode} failed: {status}"
            assert dimensions(output.read_bytes()) == (width * 2, height * 2)
            print(f"Model {mode}: tiled output passed", flush=True)
        native.glitch_upscale_shutdown()
        assert native.glitch_upscale(os.fsencode(source), os.fsencode(output), native.glitch_upscale_cancel(), 4, os.fsencode(pathlib.Path(__file__).resolve().parents[1] / "rust/models_glitch")) == 1
    finally:
        native.glitch_upscale_shutdown()
        native.glitch_upscale_shutdown()
print("Native upscale output and shutdown passed", flush=True)

