import json
import sys
from download_build_dependency_glitch import download
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REGISTRY = "https://codeflation.com/api/v4/projects/357/packages/generic/reader-models/1"


def main(output):
    output.mkdir(parents=True, exist_ok=True)
    catalog = json.loads((ROOT / "tool/ocr_models_v1_glitch.json").read_text())
    for name, spec in catalog.items():
        target = output / f"{name}.zip"
        download(f'{REGISTRY}/{name}.zip', target, spec['sha256'],
                 size=spec['size'])
        print(f"{target.name}: {target.stat().st_size} bytes")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
