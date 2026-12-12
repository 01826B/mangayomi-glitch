from pathlib import Path
import shutil
import sys
import tarfile
import tempfile
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from download_build_dependency_glitch import download

NCNN = "20260526"
MOLTEN = "v1.4.2"
HASHES = {
    "android-vulkan": "26909c92eed35afed4a966b5e9e503fcb0a529691ea3f910ec2c94a4fff52804",
    "ios": "4546a3e16f83fe9f4c6e9f3cb94037093ee03b7ff3ae8ee07b7533010f861e20",
    "ios-simulator": "ba4c9a44b39f8961dec5cdf870da2484278de12e9a14ef44564ba2dde8e7e488",
    "macos-vulkan": "e3ec1d473390a52c288968ecf1321fd2fdd25d8eaa2031a6b7d5c97f3e6961b4",
    "windows-vs2022": "5ed388b134c50ba8eb2e6605f3a16f692f26598d45113bc9794aa4857d691e26",
    "MoltenVK-macos": "f95765a6229cb7b915990a2890ce12ebe36a730b021545d3d52ae69ce4c4024e",
}


def fetch(cache, kind):
    digest = HASHES[kind]
    archive = cache / digest
    molten = kind.startswith("MoltenVK")
    name = f"{kind}.tar" if molten else f"ncnn-{NCNN}-{kind}.zip"
    project, version = ("KhronosGroup/MoltenVK", MOLTEN) if molten else ("Tencent/ncnn", NCNN)
    return download(f"https://github.com/{project}/releases/download/{version}/{name}", archive, digest)


def prepare(target, destination):
    cache = Path(__file__).resolve().parents[1] / ".dart_tool/upscale_gpu_glitch"
    cache.mkdir(parents=True, exist_ok=True)
    destination.mkdir(parents=True, exist_ok=True)
    ready = destination / "ready"
    if ready.exists() and ready.read_text() == NCNN + MOLTEN:
        return
    apple = "apple" in target
    ios = "apple-ios" in target
    if ios:
        kind = "ios-simulator" if target.endswith("-sim") or target.startswith("x86_64-") else "ios"
    else:
        kind = "macos-vulkan" if apple else "android-vulkan" if "android" in target else "windows-vs2022"
    with tempfile.TemporaryDirectory(dir=cache) as temporary:
        root = Path(temporary)
        with zipfile.ZipFile(fetch(cache, kind)) as archive:
            archive.extractall(root)
        lib = destination / "lib"
        lib.mkdir(exist_ok=True)
        if apple:
            frameworks = ("ncnn", "openmp") if ios else ("ncnn", "glslang", "openmp")
            for framework in frameworks:
                base = root / f"{framework}.framework"
                if (base / "Versions/A").exists():
                    base /= "Versions/A"
                shutil.copyfile(base / framework, lib / f"lib{framework}.a")
                if framework == "ncnn":
                    shutil.copytree(base / "Headers/ncnn", destination / "include", dirs_exist_ok=True)
            if not ios:
                with tarfile.open(fetch(cache, "MoltenVK-macos")) as archive:
                    member = next(m for m in archive.getmembers() if m.name.endswith("/static/MoltenVK.xcframework/macos-arm64_x86_64/libMoltenVK.a"))
                    with archive.extractfile(member) as source, (lib / "libMoltenVK.a").open("wb") as output:
                        shutil.copyfileobj(source, output)
        else:
            arch = target.split("-")[0]
            abi = ({"aarch64": "arm64-v8a", "armv7": "armeabi-v7a", "x86_64": "x86_64"} if "android" in target else
                   {"aarch64": "arm64", "x86_64": "x64", "i686": "x86"})[arch]
            base = root / f"ncnn-{NCNN}-{kind}" / abi
            shutil.copytree(base / "include/ncnn", destination / "include", dirs_exist_ok=True)
            for source in (base / "lib").iterdir():
                if source.suffix in (".a", ".lib"):
                    shutil.copyfile(source, lib / source.name)
    (destination / "ready").write_text(NCNN + MOLTEN)


if __name__ == "__main__":
    prepare(sys.argv[1], Path(sys.argv[2]))
