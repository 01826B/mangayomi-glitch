import shutil
import subprocess
import sys
from pathlib import Path

import coremltools as ct
import numpy as np
import onnxruntime
import torch
import torch.nn.functional as F

ROOT = Path(__file__).resolve().parents[1]
MODELS = ROOT / "rust" / "models_glitch"
OUT = ROOT / "assets" / "coreml_glitch"
NPU = ROOT / "assets" / "npu_glitch"
FP16_TAG = 0x01306B47
TILE = 256
SPECS = {
    "janai-span": "janai-span-x2",
    "waifu2x": "waifu2x-upconv7-art",
    "realesrgan": "realesr-animevideov3-x2",
    "realcugan": "realcugan-x2-conservative",
}
GAPS = 384


class Bin:
    def __init__(self, path):
        self.data = path.read_bytes()
        self.pos = 0

    def tagged(self, count):
        tag = int.from_bytes(self.data[self.pos:self.pos + 4], "little")
        self.pos += 4
        if tag == 0:
            out = np.frombuffer(self.data, "<f4", count, self.pos)
            self.pos += count * 4
        elif tag == FP16_TAG:
            out = np.frombuffer(self.data, "<f2", count, self.pos).astype(np.float32)
            self.pos += (count * 2 + 3) // 4 * 4
        else:
            raise ValueError(f"weight tag {tag:#x}")
        return torch.from_numpy(out.copy())

    def raw(self, count):
        out = np.frombuffer(self.data, "<f4", count, self.pos)
        self.pos += count * 4
        return torch.from_numpy(out.copy())


def parse_param(path):
    lines = path.read_text().split("\n")
    assert lines[0].strip() == "7767517"
    layers = []
    for line in lines[2:]:
        if not line.strip():
            continue
        parts = line.split()
        kind, name, nin, nout = parts[0], parts[1], int(parts[2]), int(parts[3])
        ins = parts[4:4 + nin]
        outs = parts[4 + nin:4 + nin + nout]
        params = {}
        for kv in parts[4 + nin + nout:]:
            k, v = kv.split("=", 1)
            k = int(k)
            if k <= -23300:
                params[-(k + 23300)] = [float(x) for x in v.split(",")[1:]]
            else:
                params[k] = float(v) if ("." in v or "e" in v) else int(v)
        layers.append((kind, name, ins, outs, params))
    return layers


def activation(x, params):
    kind = params.get(9, 0)
    if kind == 0:
        return x
    if kind == 1:
        return F.relu(x)
    if kind == 2:
        return F.leaky_relu(x, params[10][0])
    if kind == 4:
        return torch.sigmoid(x)
    raise ValueError(f"activation {kind}")


class NcnnNet(torch.nn.Module):
    def __init__(self, param_path, bin_path):
        super().__init__()
        self.layers = parse_param(param_path)
        self.channels = {}
        self.pools = []
        bin = Bin(bin_path)
        self.weights = torch.nn.ParameterDict()
        for kind, name, _, _, p in self.layers:
            key = name.replace(".", "_")
            if kind in ("Convolution", "Deconvolution"):
                out, kw = p[0], p[1]
                kh = p.get(11, kw)
                size = p[6]
                cin = size // (out * kw * kh)
                w = bin.tagged(size).view(out, cin, kh, kw)
                if kind == "Deconvolution":
                    w = w.permute(1, 0, 2, 3).contiguous()
                self.weights[key + "_w"] = torch.nn.Parameter(w, requires_grad=False)
                if p.get(5, 0):
                    self.weights[key + "_b"] = torch.nn.Parameter(bin.raw(out), requires_grad=False)
            elif kind == "InnerProduct":
                out, size = p[0], p[2]
                self.weights[key + "_w"] = torch.nn.Parameter(bin.tagged(size).view(out, size // out), requires_grad=False)
                if p.get(1, 0):
                    self.weights[key + "_b"] = torch.nn.Parameter(bin.raw(out), requires_grad=False)
            elif kind == "PReLU":
                self.weights[key + "_s"] = torch.nn.Parameter(bin.raw(p[0]), requires_grad=False)
        assert bin.pos == len(bin.data), (bin.pos, len(bin.data))

    def forward(self, x, gaps=None):
        blobs = {}
        means = []
        for kind, name, ins, outs, p in self.layers:
            key = name.replace(".", "_")
            if kind == "Input":
                blobs[outs[0]] = x
                continue
            a = [blobs[i] for i in ins]
            if kind == "Split":
                for o in outs:
                    blobs[o] = a[0]
                continue
            if kind == "Convolution":
                y = F.conv2d(a[0], self.weights[key + "_w"], self.weights.get(key + "_b"), stride=p.get(3, 1), padding=p.get(4, 0), dilation=p.get(2, 1))
                y = activation(y, p)
            elif kind == "Deconvolution":
                y = F.conv_transpose2d(a[0], self.weights[key + "_w"], self.weights.get(key + "_b"), stride=p.get(3, 1), padding=p.get(4, 0))
                y = activation(y, p)
            elif kind == "PReLU":
                y = F.prelu(a[0], self.weights[key + "_s"])
            elif kind == "Pooling":
                assert p.get(0, 0) == 1 and p.get(4, 0) == 1
                y = a[0].mean(dim=(2, 3))
                means.append(y)
                if key not in self.pools:
                    self.pools.append(key)
                    self.channels[key] = int(y.shape[1])
                if gaps is not None:
                    offset = sum(self.channels[k] for k in self.pools[:self.pools.index(key)])
                    y = gaps[:, offset:offset + self.channels[key]]
            elif kind == "InnerProduct":
                y = activation(F.linear(a[0].flatten(1), self.weights[key + "_w"], self.weights.get(key + "_b")), p)
            elif kind == "BinaryOp":
                l, r = (a[0], p[2]) if p.get(1, 0) else a
                if isinstance(r, torch.Tensor) and r.dim() == 2 and l.dim() == 4:
                    r = r[:, :, None, None]
                op = p.get(0, 0)
                assert op in (0, 1, 2), op
                y = l * r if op == 2 else l - r if op == 1 else l + r
            elif kind == "Crop":
                assert [int(ax) for ax in p[11]] == [-2, -1]
                (s0, s1), (e0, e1) = [int(v) for v in p[9]], [int(v) for v in p[10]]
                y = a[0][:, :, s0:e0, s1:e1]
            elif kind == "Interp":
                mode = {1: "nearest", 2: "bilinear", 3: "bicubic"}[p[0]]
                scale = p[1]
                if mode == "bicubic" and scale == 0.5:
                    channels = self.channels.setdefault(key, int(a[0].shape[1]))
                    taps = torch.tensor([-0.09375, 0.59375, 0.59375, -0.09375], dtype=a[0].dtype)
                    kernel = (taps[:, None] * taps[None, :]).expand(channels, 1, 4, 4)
                    y = F.conv2d(F.pad(a[0], (1, 1, 1, 1), mode="replicate"), kernel, stride=2, groups=channels)
                else:
                    kwargs = {} if mode == "nearest" else {"align_corners": bool(p.get(6, 0))}
                    y = F.interpolate(a[0], scale_factor=scale, mode=mode, **kwargs)
            elif kind == "Swish":
                y = F.silu(a[0])
            elif kind == "Sigmoid":
                y = torch.sigmoid(a[0])
            elif kind == "Concat":
                y = torch.cat(a, dim=p.get(0, 0) + 1)
            elif kind == "PixelShuffle":
                y = F.pixel_shuffle(a[0], p[0])
            else:
                raise ValueError(kind)
            blobs[outs[0]] = y
        out = blobs[self.layers[-1][3][0]]
        return (out, torch.cat(means, 1)) if means else out


class Stats(torch.nn.Module):
    def __init__(self, net):
        super().__init__()
        self.net = net

    def forward(self, x):
        return self.net(x)[1]


class Apply(torch.nn.Module):
    def __init__(self, net):
        super().__init__()
        self.net = net

    def forward(self, x, gaps):
        return self.net(x, gaps)[0]


def export(name, tile):
    base = MODELS / SPECS[name]
    net = NcnnNet(base.with_suffix(".param"), base.with_suffix(".bin")).eval()
    torch.manual_seed(336)
    example = torch.rand(1, 3, tile, tile)
    if name == "janai-span":
        from PIL import Image
        y, x = np.mgrid[:145, :259]
        pixels = np.stack(((x * 13 + y) % 256, (y * 7 + x) % 256,
                           np.where((x % 19 < 3) | (y % 23 < 2), 20, 240)), axis=-1).astype(np.uint8)
        tensor = torch.from_numpy(pixels.transpose(2, 0, 1).copy()).float()[None] / 255
        with torch.no_grad():
            reference = net(F.pad(tensor, (21, 21, 21, 21), mode="replicate"))[0, :, 42:-42, 42:-42]
        image = reference.permute(1, 2, 0).clamp(0, 1).mul(255).round().byte().numpy()
        Image.fromarray(image).save(ROOT / "test/glitch/modules/manga/reader/fixtures/janai_span_reference_glitch.png")
    if name == "realcugan":
        with torch.no_grad():
            gaps = net(example)[1]
        assert gaps.shape == (1, GAPS)
        convert(f"{name}-stats", Stats(net), {"image": example}, "gaps")
        convert(name, Apply(net), {"image": example, "gaps": gaps}, "upscaled")
        return
    convert(name, net, {"image": example}, "upscaled")


def convert(name, module, inputs, output):
    module = module.eval()
    values = list(inputs.values())
    with torch.no_grad():
        reference = module(*values)
        traced = torch.jit.trace(module, values)
    model = ct.convert(
        traced,
        inputs=[ct.TensorType(name=k, shape=v.shape, dtype=np.float32) for k, v in inputs.items()],
        outputs=[ct.TensorType(name=output, dtype=np.float32)],
        convert_to="mlprogram",
        compute_precision=ct.precision.FLOAT16,
        minimum_deployment_target=ct.target.iOS16,
    )
    package = OUT / f"{name}.mlpackage"
    shutil.rmtree(package, ignore_errors=True)
    model.save(str(package))
    compiled = OUT / f"{name}.mlmodelc"
    shutil.rmtree(compiled, ignore_errors=True)
    subprocess.run(["xcrun", "coremlcompiler", "compile", str(package), str(OUT)], check=True)
    shutil.rmtree(package)
    scale = 1.0 if output == "upscaled" else float(np.abs(reference.numpy()).max())
    units = [ct.ComputeUnit.ALL]
    if name == "janai-span":
        units += [ct.ComputeUnit.CPU_AND_GPU, ct.ComputeUnit.CPU_AND_NE]
    for unit in units:
        check = ct.models.CompiledMLModel(str(compiled), compute_units=unit)
        out = check.predict({k: v.numpy() for k, v in inputs.items()})[output]
        delta = np.abs(out - reference.numpy()) / scale
        error, mean = float(delta.max()), float(delta.mean())
        maximum = 0.1 if name == "janai-span" and unit != ct.ComputeUnit.CPU_AND_GPU else 0.02
        assert out.shape == tuple(reference.shape) and error < maximum and mean < 0.01, (out.shape, error, mean)
        print(name, unit, tuple(out.shape), f"max error {error:.5f}, mean {mean:.5f}")
    onnx_path = NPU / f"{name}.onnx"
    torch.onnx.export(
        module,
        tuple(values),
        str(onnx_path),
        input_names=list(inputs),
        output_names=[output],
        opset_version=17,
        dynamo=False,
    )
    session = onnxruntime.InferenceSession(str(onnx_path), providers=["CPUExecutionProvider"])
    out = session.run([output], {k: v.numpy() for k, v in inputs.items()})[0]
    error = float(np.abs(out - reference.numpy()).max()) / scale
    assert out.shape == tuple(reference.shape) and error < 1e-3, (out.shape, error)
    print(name, "onnx", onnx_path.stat().st_size, f"max abs error {error:.5f}")


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    NPU.mkdir(parents=True, exist_ok=True)
    for name in sys.argv[1:] or list(SPECS):
        export(name, TILE)
