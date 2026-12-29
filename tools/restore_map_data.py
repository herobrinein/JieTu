#!/usr/bin/env python3
"""从本地安装包或界图 1.0 发布附件恢复图资，写入前校验全部文件。"""
import argparse
import hashlib
import json
import tempfile
import shutil
from urllib.request import Request, urlopen
from pathlib import Path
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parent.parent


def entries():
    manifest = json.loads(Path(__file__).with_name("map-data.json").read_text(encoding="utf-8"))
    if manifest.get("type") != "jietu-map-data-v2":
        raise ValueError("需要当前图资清单")
    for file in manifest["files"]:
        target = ROOT / file["destination"]
        if ROOT not in target.resolve().parents or target.is_symlink():
            raise ValueError("图资目标路径无效")
        yield file, target


def verify(stream, entry, target=None):
    digest = hashlib.sha256()
    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
        digest.update(chunk)
        if target is not None:
            target.write(chunk)
    if digest.hexdigest() != entry["sha256"]:
        raise ValueError("图资与本次构建清单不匹配，请勿使用旧包 " + entry["destination"])


def restore(package):
    with ZipFile(package) as archive, tempfile.TemporaryDirectory(dir=ROOT) as temporary:
        checked = []
        for i, (entry, destination) in enumerate(entries()):
            key = entry["archivePath"]
            if archive.namelist().count(key) != 1 or archive.getinfo(key).file_size != entry["size"]:
                raise ValueError("包内图资缺失、重复或大小不符 " + key)
            staged = Path(temporary) / str(i)
            with archive.open(key) as source, staged.open("wb") as target:
                verify(source, entry, target)
            checked.append((staged, destination))
        for staged, destination in checked:
            destination.parent.mkdir(parents=True, exist_ok=True)
            staged.replace(destination)
            print(destination.relative_to(ROOT))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    action = parser.add_mutually_exclusive_group()
    action.add_argument("package", type=Path, nargs="?", help="本地安装包，省略时从 GitHub Releases 获取")
    action.add_argument("--check", action="store_true", help="只校验工作区文件")
    args = parser.parse_args()
    if args.check:
        for entry, destination in entries():
            with destination.open("rb") as source:
                verify(source, entry)
            print("通过", destination.relative_to(ROOT))
    elif args.package:
        restore(args.package)
    else:
        manifest=json.loads(Path(__file__).with_name("map-data.json").read_text(encoding="utf-8"))
        url=manifest["download"]
        if not url.startswith("https://github.com/herobrinein/JieTu/releases/download/"):
            raise ValueError("请检查下载来源")
        with tempfile.TemporaryDirectory() as directory:
            package=Path(directory)/"release"
            request=Request(url, headers={"User-Agent":"JieTu-map-restore/1.0"})
            with urlopen(request,timeout=120) as response, package.open("wb") as out:
                shutil.copyfileobj(response,out,1024*1024)
            restore(package)


if __name__ == "__main__":
    main()
