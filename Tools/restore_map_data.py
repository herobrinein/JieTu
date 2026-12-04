#!/usr/bin/env python3
"""从本项目发布附件恢复原生构建使用的地图数据。"""
import argparse
import hashlib
import json
import shutil
import tempfile
from pathlib import Path
from urllib.request import urlopen
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parent.parent


def restore(package, manifest):
    with ZipFile(package) as archive, tempfile.TemporaryDirectory(dir=ROOT) as temporary:
        checked = []
        for entry in manifest["files"]:
            staged = Path(temporary) / Path(entry["destination"]).name
            digest = hashlib.sha256()
            with archive.open(entry["archivePath"]) as source, staged.open("wb") as target:
                for chunk in iter(lambda: source.read(1024 * 1024), b""):
                    digest.update(chunk)
                    target.write(chunk)
            if digest.hexdigest() != entry["sha256"]:
                raise ValueError(f"文件校验失败：{entry['destination']}")
            checked.append((staged, ROOT / entry["destination"]))
        for staged, destination in checked:
            destination.parent.mkdir(parents=True, exist_ok=True)
            staged.replace(destination)
            print(destination.relative_to(ROOT))


def main():
    manifest = json.loads(Path(__file__).with_name("map-data.json").read_text(encoding="utf-8"))
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", type=Path, nargs="?", help="已下载的 IPA 或 APK。省略时从 GitHub Releases 获取。")
    args = parser.parse_args()
    if args.package:
        restore(args.package, manifest)
        return
    with tempfile.TemporaryDirectory() as temporary:
        package = Path(temporary) / "release-package"
        with urlopen(manifest["download"], timeout=60) as response, package.open("wb") as target:
            shutil.copyfileobj(response, target)
        restore(package, manifest)


if __name__ == "__main__":
    main()
