#!/usr/bin/env python3
"""把「网页版/epub分支/reader-prototype.html」同步成 iOS 壳的 Resources/index.html。

用法（在 iOS 目录下）：python3 sync_page.py

页面是单文件自包含（背景图 base64 内联），所以整份拷贝即可。
改完页面后跑一次这个脚本，再重新编包；壳代码（Reader/App/*.swift）不用动。
"""
from pathlib import Path
import hashlib
import shutil
import sys

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
SRC = ROOT / "网页版" / "epub分支" / "reader-prototype.html"
DST = HERE / "Reader" / "Resources" / "index.html"


def md5(path: Path) -> str:
    return hashlib.md5(path.read_bytes()).hexdigest()


def main() -> int:
    if not SRC.exists():
        print(f"找不到源页面：{SRC}", file=sys.stderr)
        print("（这个脚本假设 iOS/ 与 网页版/ 平级；如果只拿走了 iOS 文件夹，直接改 Resources/index.html 即可）",
              file=sys.stderr)
        return 1
    DST.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(SRC, DST)
    print(f"同步完成：{DST}")
    print(f"  md5 = {md5(DST)}  ({DST.stat().st_size:,} 字节)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
