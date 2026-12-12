# Manga upscale

Limits: 2 million source pixels, 8192 per side, no animation/transparency.
CPU inference uses one job at a time; cancellation is checked between tiles.
`glitch_upscale_pause` holds the tile loop in place during reader interaction;
a cancelled generation or shutdown exits a paused loop immediately.
waifu2x matrix operations use at most two threads; Anime4K stays single-threaded.
The inference state is reused between tiles within each image.
Results are temporary files capped at 128 MiB / 64 files (visible pages kept).
Original images are never overwritten. Remove the Rust module/dependency,
Dart _glitch files, hooks, model, and license asset to remove the feature.

## Device model installation

Model settings installs, cancels and deletes models on this device. Nothing is
downloaded at startup. Stored selections and existing image caches are preserved;
an uninstalled local selection displays originals until installed again. Remote
upscaling and MetalFX need no model download. A prepared Android NPU can run
without the GPU/CPU bundle; that bundle is only needed for local fallback. Installation files live in the
platform cache directory, outside settings backup and LiveSync; the OS can evict
them, after which the model must be downloaded again.

The catalog pins existing revision 1 packages at `/models/1`: Android and
desktop use `desktop-<mode>.zip`; Apple uses `apple-<mode>.zip`. All bytes match
the current 2x weights. Apple packages retain both CoreML and Rust fallback
models; QNN remains in the separate NPU preparation bundle. The original
15-package publisher and frozen catalog remain unchanged for 0.9.329 clients.
OpenComic Fast v3, ArtCNN C4F32 and Fallin Soft are 2× ncnn models stored in
Flutter ZIP assets. They can be installed from Model management while offline.
The new models run through ncnn on Android, iOS, macOS and Windows. iOS uses
the CPU build of ncnn. Each bundled ZIP includes its model license and source.

Before loading, the store checks file types, sizes and SHA-256. Inference holds
a model lease until completion; deletion is refused while it is used. Both
downloaded and bundled ZIPs are verified before installation.

## Anime4K

Source: https://github.com/bloc97/Anime4K/tree/4029bf701ecaa15f163cdc49cffe5501c1acf410
`glsl/Upscale/Anime4K_Upscale_CNN_x2_S.glsl`, MIT (assets/anime4k_license_glitch.txt).
Rebuild with `tool/export_anime4k_glitch.py` (Python onnx + numpy).
Source SHA256: 4c53ec2e287908f7ee7bcb266b0170421626d663576468b7d7dafc62962649a4
Four convolutions, signed feature channels, pixel shuffle residual over bilinear RGB.
This is a tiled CPU port for still images, not the real-time GPU video shader.
Replicated image halos can differ from shader clamping at outer image boundaries.
The fixture uses an independent NumPy implementation of shader weights and sampling;
native output must match within one 8-bit intensity level.


## waifu2x

Source: https://github.com/nagadomi/waifu2x/tree/cc385f97a9debfe611316aabfd5d8bb30ba2dbeb
`models/upconv_7/art/scale2.0x_model.json`, MIT (assets/waifu2x_license_glitch.txt).
Source SHA256: 8e5e66b0826607d29c038d5b8399b71fe9cc23950eb5ec57be5ab1f865f1ca31
Rebuild model and independent full-image NumPy fixture with
`tool/export_waifu2x_glitch.py` (Python onnx + numpy + Pillow).
Six valid convolutions with leaky ReLU (0.1), then stride-2 transposed convolution.
Mode 1 uses UpConv7, also named Waifu2x (Fast) in
HaoweiLi97/mihon_img_upscale (deef391578f376dbf3ed7efc2c125fc5823a91b5).
GPU execution uses ncnn 20260526 with 128-pixel tiles / 7-pixel border.
Android and Windows use Vulkan; iOS and macOS statically link MoltenVK v1.4.2
(public API build) to execute through Metal. GPU initialization/inference failure
falls back to the existing CPU path (64-pixel tiles). Anime4K is unchanged.
Cancellation is checked between tiles, before fallback, and before publishing a file.
GPU weights use the official FP16 ncnn export; FP16 storage is enabled, FP16
arithmetic is disabled. CPU output must match the independent FP32 reference
within one intensity level; GPU within three, including 128-pixel tile seams.

The GPU .param/.bin are from nihui/waifu2x-ncnn-vulkan commit
64914665c45893135c9e50c1c296170a121b9f77,
`models/models-upconv_7_anime_style_art_rgb/scale2.0x_model.{param,bin}`.
These are scale-only weights, not noise0 denoising weights.

## Real-ESRGAN

Source: https://github.com/xinntao/Real-ESRGAN release v0.2.5.0,
`realesrgan-ncnn-vulkan-20220424-ubuntu.zip` (SHA256
e5aa6eb131234b87c0c51f82b89390f5e3e642b7b70f2b9bbe95b6a285a40c96),
`models/realesr-animevideov3-x2.{param,bin}`, BSD-3-Clause
(assets/realesrgan_license_glitch.txt).
param SHA256: b88ff4f00ebf019a7fdac17fdd45a7fd3665d37509efc5baf2e4da2e24420a04
bin SHA256: 548a36f9c3f4ab8da56cd3b13badf23968bee207b396dad14d04b830e5f2ab2d
SRVGGNetCompact: 18 same-padded 3x3 convolutions (64 features, PReLU), pixel
shuffle x4 over a nearest-neighbour residual, then bicubic half-scale to x2.
Mode 4 runs GPU only through the waifu2x tile loop with 128-pixel tiles and a
20-pixel clamped border (receptive field 18 px plus the half-scale filter), and
the centre of each 2x output tile is kept. Fully grey sources keep neutral output
like Real-CUGAN. Mac M4 warm medians on a synthetic 1024x1444 page: 1.53 s
(Real-CUGAN 2.42 s, waifu2x 0.57 s); 762x1080: 0.86 s (1.34 s, 0.29 s).

Native build SDKs are downloaded at build time by
`tool/prepare_upscale_gpu_glitch.py` using Python 3, pinned URLs and SHA256.
They are cached in `.dart_tool/upscale_gpu_glitch`; no runtime download occurs.
Third-party notices are bundled in `assets/upscale_gpu_license_glitch.txt`.
Windows packages include the MSVC/OpenMP runtime through
`windows/upscale_glitch.cmake`. Apple podspec hooks link required system frameworks.
Remove `rust/build.rs`, `rust/native_glitch`, `upscale_gpu_glitch.rs`, GPU model
files, SDK preparation script, license, and Apple/Windows build hooks to remove
GPU execution; restore the CPU-only dispatch in `upscale_glitch.rs`.

Validation on 600x800 synthetic input (1200x1600 output): Android Adreno 840
integrated native file read/inference/write took 1.127s cold, 0.515/0.526/0.533s
warm, versus CPU 7.951s median in the preceding four-run comparison. Different
runs have thermal/scheduling variation; these are not general device guarantees.
Peak native process RSS was ~90 MiB versus ~36 MiB CPU; GPU driver memory is not
fully represented by RSS. Warm mid-job cancellation returned in 0.113s after a
cancel request at 0.100s; the next page completed in 0.531s.
Mac M4 inference-only was 0.244-0.295s plus initial preparation ~1.46s.
Android and Mac output differed from CPU by at most 3/255 on the benchmark.

## Core ML (Apple Neural Engine)

`tool/export_coreml_glitch.py` reads the ncnn `.param/.bin` above into PyTorch
(same weights, ncnn parity within 3e-5), converts them with coremltools
(mlprogram, fp16, iOS 16, fixed 256x256 input tile) and compiles them into
`assets/coreml_glitch/*.mlmodelc` (packaged for Apple model downloads). Real-ESRGAN's
bicubic half-scale is a fixed 4-tap depthwise convolution
(-0.09375, 0.59375, 0.59375, -0.09375, stride 2). Real-CUGAN is two models:
`realcugan-stats` returns the four global-pooling means of a tile (384 values)
and `realcugan` takes their average over all tiles as the `gaps` input, the
same two-pass scheme as the Rust GPU path. The Swift runner
(`native_glitch/apple/CoreMLUpscaleGlitch.swift`) pads with reflect
(waifu2x 7, Real-CUGAN 18) or clamp (Real-ESRGAN 20) and keeps the centre of
each tile. Mac M4 per 256 tile: Real-CUGAN 9 ms, Real-ESRGAN 12 ms, waifu2x
5 ms on the Neural Engine (27, 19 and 17 ms on the Core ML GPU path).
`tool/check_coreml_glitch.swift` runs the three models on gradients and
rejects seams or drift. Regenerate after changing the ncnn models:
`python3 tool/export_coreml_glitch.py` (needs torch, coremltools, Xcode).

## ONNX (Android NPU)

The same tool also writes `assets/npu_glitch/*.onnx` (opset 17, float32 I/O,
same 256 tiles and the same `realcugan-stats`/`realcugan` split; bundled for
Android only, 14.8 MB) and checks each file against the PyTorch reference with
onnxruntime CPU (max error 1e-5). `NpuUpscaleGlitch.kt` runs them with ONNX
Runtime 1.29.0 and the QNN execution provider (`libQnnHtp.so`, fp16 HTP) on
Qualcomm devices with arm64; the `supported` probe requires a QNN session for
waifu2x to be created, otherwise the Dart side keeps the Rust path. Tiling,
padding and the global-pooling average mirror the Swift runner.

## Local JaNai (SPAN)

Mode 8 is `2x_IllustrationJaNai_V3detail_SPAN_S_40k_fp16` from
https://github.com/the-database/MangaJaNai/releases/tag/3.0.0 . It is a colour
illustration model, separate from the remote MangaJaNai ESRGAN selection
(modes 5/6). Attribution and CC BY-NC 4.0 terms are bundled in
`assets/mangajanai_license_glitch.txt`.

The ncnn conversion is the same `illustrationjanai.param/bin` used by the
Glitch assistant. Param SHA256:
`2b0a04ad8519d2bc526227e7fedde9b7ebe7bce2f42476ad73c3431c49928bdc`;
bin SHA256:
`d4c63e39f0c91672276bdea467e6857a17eb18d37ecbced19afe29bc7bce5b3e`.
Six SPAN blocks, 48 features, six sigmoid attention gates, concatenation and
2x pixel shuffle use a 21-pixel clamped halo. GPU uses 128-pixel output regions;
Core ML / ONNX use fixed 256-pixel input tiles and keep the central 214 pixels.
Regenerate the Apple/Android assets and full-image reference fixture with
`python tool/export_coreml_glitch.py janai-span` (also requires Pillow).

Core ML is FP16 so its convolutions can run on the Neural Engine. This model
is more sensitive to FP16 accumulation than the earlier models: on seeded
random-noise input, Apple M4 maximum/mean absolute error against FP32 is
0.08562/0.00940 on Neural Engine, versus 0.00569/0.00044 on Core ML GPU.
The exporter checks both paths separately, plus ONNX parity. On smooth colour
gradients the integrated Neural Engine runner differs by at most 1/255 and
has no tile seam; 1301x901 to 2602x1802 took 1.59 s in the local check.
These are calibration inputs, not a guarantee for all pages or devices.
The existing Neural Engine toggle chooses this path; the default ncnn GPU
path matches the full-image rough-pattern fixture within 3/255.

Android release builds keep ONNX Runtime's Java classes because JNI resolves
them by name. `tool/check_android_npu_glitch.py` validates the actual APK's
DEX class definitions before CI packages it; removing these classes causes
`convertToTensorInfo` to abort before Kotlin error handling can run.

Fold8 (SM-F971N / SM8850, Android 17) verification used a separate minified
release probe with the production Kotlin inference body and production
ProGuard rule. All four models passed 259x145 gradient-to-518x290 checks;
profiles contained QNNExecutionProvider nodes only, with CPU fallback disabled.
The V81 skeleton loaded successfully. Cold totals (including session compilation)
were 552 ms waifu2x, 1214 ms Real-ESRGAN, 3724 ms Real-CUGAN, 4325 ms JaNai SPAN.
These are cold probe timings, not warm reader performance. The app declares
optional FastRPC vendor libraries and uses the absolute QNN backend path.
Only the current model and its optional statistics model remain loaded; a
model switch closes earlier sessions. SessionOptions and per-tile tensors close
on failure as well. An unsupported QNN session returns -3 for the existing GPU
fallback instead of silently running the ONNX model on CPU.
