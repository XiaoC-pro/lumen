#!/usr/bin/env python3
"""修第三方插件在 AGP 9 / 新版 Flutter 下过不去的构建脚本。

CI（Linux/macOS）与本机共用这一份逻辑，本机对应 toolchain/patch_pubcache.ps1。

三件事：
1. flutter_inappwebview_android 用了已废弃的 getDefaultProguardFile('proguard-android.txt')，
   AGP 9 直接拒绝 → 换 proguard-android-optimize.txt。
2. 插件 android/src/main/AndroidManifest.xml 里残留的 package="..." 属性，AGP 9 不再允许
   在库清单里声明命名空间 → 删掉（命名空间由根 build.gradle.kts 注入）。
3. 部分插件写死 compileSdk 34，使用方被要求 >= 36 → 抬到 36。

幂等，跑几次都行。用法：
    python toolchain/ci_patch_pubcache.py [pub_cache_dir]
不给参数时用 $PUB_CACHE，再不行用 ~/.pub-cache。
"""

from __future__ import annotations

import os
import re
import sys
from pathlib import Path


def pub_cache_dir() -> Path:
    if len(sys.argv) > 1:
        return Path(sys.argv[1]).expanduser()
    env = os.environ.get("PUB_CACHE")
    if env:
        return Path(env).expanduser()
    return Path.home() / ".pub-cache"


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="surrogateescape")


def write(path: Path, text: str) -> None:
    path.write_text(text, encoding="utf-8", errors="surrogateescape")


def fix_proguard(cache: Path) -> int:
    n = 0
    for path in cache.rglob("build.gradle"):
        if "inappwebview" not in str(path):
            continue
        text = read(path)
        if "proguard-android.txt" not in text:
            continue
        write(path, text.replace("proguard-android.txt", "proguard-android-optimize.txt"))
        n += 1
        print(f"[proguard] {path}")
    return n


def fix_manifest_package(cache: Path) -> int:
    n = 0
    pattern = re.compile(r'<manifest[^>]*?\spackage="[^"]+"')
    for path in cache.rglob("AndroidManifest.xml"):
        if not str(path).replace("\\", "/").endswith("/android/src/main/AndroidManifest.xml"):
            continue
        text = read(path)
        new = pattern.sub(lambda m: re.sub(r'\s+package="[^"]+"', "", m.group(0)), text, count=1)
        if new != text:
            write(path, new)
            n += 1
            print(f"[manifest] {path}")
    return n


def fix_compile_sdk(cache: Path) -> int:
    n = 0
    for path in cache.rglob("build.gradle"):
        if not str(path).replace("\\", "/").endswith("/android/build.gradle"):
            continue
        text = read(path)
        new = re.sub(r"(?m)^(\s*compileSdkVersion\s+)34\b", r"\g<1>36", text)
        new = re.sub(r"(?m)^(\s*compileSdk\s*=\s*)34\b", r"\g<1>36", new)
        new = re.sub(r"(?m)^(\s*compileSdkVersion\s+)flutter\.compileSdkVersion", r"\g<1>36", new)
        if new != text:
            write(path, new)
            n += 1
            print(f"[compileSdk] {path}")
    return n


def main() -> int:
    cache = pub_cache_dir()
    if not cache.is_dir():
        print(f"pub cache 不存在：{cache}")
        return 1
    print(f"pub cache = {cache}")
    p = fix_proguard(cache)
    m = fix_manifest_package(cache)
    s = fix_compile_sdk(cache)
    print(f"完成：proguard={p} manifest={m} compileSdk={s}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
