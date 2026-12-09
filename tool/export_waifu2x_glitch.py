import hashlib
import json
from pathlib import Path
from urllib.request import urlopen

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
URL = ("https://raw.githubusercontent.com/nagadomi/waifu2x/"
       "cc385f97a9debfe611316aabfd5d8bb30ba2dbeb/"
       "models/upconv_7/art/scale2.0x_model.json")
source = urlopen(URL, timeout=30).read()
assert hashlib.sha256(source).hexdigest() == "8e5e66b0826607d29c038d5b8399b71fe9cc23950eb5ec57be5ab1f865f1ca31"
layers = json.loads(source)
nodes, weights = [], []
previous = "input"
for i, layer in enumerate(layers):
    w = np.asarray(layer["weight"], dtype=np.float32)
    b = np.asarray(layer["bias"], dtype=np.float32)
    weights.extend([numpy_helper.from_array(w, f"w{i}"),
                    numpy_helper.from_array(b, f"b{i}")])
    last = i == len(layers) - 1
    nodes.append(helper.make_node(
        "ConvTranspose" if last else "Conv",
        [previous, f"w{i}", f"b{i}"], [f"conv{i}"],
        strides=[layer["dH"], layer["dW"]],
        pads=[layer["padH"], layer["padW"]] * 2))
    previous = f"conv{i}"
    if not last:
        nodes.append(helper.make_node("LeakyRelu", [previous], [f"act{i}"], alpha=0.1))
        previous = f"act{i}"
model = helper.make_model(helper.make_graph(
    nodes, "waifu2x-upconv7-art",
    [helper.make_tensor_value_info("input", TensorProto.FLOAT, [1, 3, 78, 78])],
    [helper.make_tensor_value_info(previous, TensorProto.FLOAT, [1, 3, 128, 128])],
    weights), opset_imports=[helper.make_opsetid("", 13)], ir_version=8)
onnx.checker.check_model(model)
onnx.save(model, ROOT / "rust/models_glitch/waifu2x-upconv7-art.onnx")

y, x = np.indices((83, 97))
pixels = np.repeat(np.where((x % 19 < 3) | (y % 23 < 2), 20, 240)[..., None], 3, axis=2)
value = np.pad(pixels.astype(np.float32).transpose(2, 0, 1) / 255,
               ((0, 0), (7, 7), (7, 7)), mode="edge")
for layer in layers[:-1]:
    w = np.asarray(layer["weight"], dtype=np.float32)
    patches = np.lib.stride_tricks.sliding_window_view(value, (3, 3), axis=(1, 2))
    value = np.einsum("cyxij,ocij->oyx", patches, w, optimize=True)
    value += np.asarray(layer["bias"], dtype=np.float32)[:, None, None]
    value = np.maximum(value, value * 0.1)
w = np.asarray(layers[-1]["weight"], dtype=np.float32)
h, width = value.shape[1:]
out = np.zeros((3, h * 2 + 2, width * 2 + 2), dtype=np.float32)
for ky in range(4):
    for kx in range(4):
        out[:, ky:ky + h * 2:2, kx:kx + width * 2:2] += np.einsum(
            "cyx,co->oyx", value, w[:, :, ky, kx], optimize=True)
out = out[:, 3:-3, 3:-3] + np.asarray(layers[-1]["bias"], dtype=np.float32)[:, None, None]
pixels = np.floor(np.clip(out, 0, 1).transpose(1, 2, 0) * 255 + 0.5).astype(np.uint8)
Image.fromarray(pixels).save(ROOT / "test/glitch/modules/manga/reader/fixtures/waifu2x_reference_glitch.png")
print("Source SHA256:", hashlib.sha256(source).hexdigest())
