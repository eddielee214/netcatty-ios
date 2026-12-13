#!/usr/bin/env python3
"""把桌面版用到的图标做成 Xcode 资源(矢量 SVG imageset)：
- 发行版 logo：桌面版 public/distro/*.svg
- 界面图标：lucide-static(版本和桌面版 lucide-react 一致)

iOS 的 SVG 渲染器读不懂紧凑写法的圆弧参数(如 "a3 3 0 01-.99.05"，标志位 0、1 连写)，
会把 Debian 这类图标画花，所以先把 path 数据重新规范化成带分隔符的写法，形状不变。

用法: make-assets.py <桌面版源码目录> <lucide-static 包目录>
"""
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "NetcattyIOS", "Assets.xcassets")

# 界面里用到的 lucide 图标(文件名 = lucide 名)
LUCIDE = """
layout-grid key book-marked settings menu search plus chevron-down chevron-right chevron-left x clock pin star
folder-tree folder folder-lock server cloud cloud-off refresh-ccw copy unplug plug fingerprint square-terminal
terminal keyboard ellipsis-vertical cpu memory-stick hard-drive arrow-down-to-line arrow-up-from-line activity
check sun monitor moon palette app-window file-type sparkles shield user-plus user-round badge-check import
trash-2 pencil clipboard-paste paperclip globe clock-3 log-out circle-x circle-alert github newspaper usb
arrow-left arrow-right arrow-up arrow-down corner-down-left delete keyboard-off list play info
database router code box network wifi lock container zap server-cog file history wand-sparkles download upload
bug message-circle languages log-in user
tag grip-vertical sort-asc sort-desc calendar calendar-clock check-square square folder-plus edit-2 clipboard-copy
folder-open file-symlink eye-off sliders-horizontal rotate-ccw file-code notebook-text chevron-up file-text link files
circle-check triangle-alert map-pin key-round settings-2 heart-pulse link-2 eye
""".split()

NUM = r"[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?"
ARITY = {"m": 2, "l": 2, "h": 1, "v": 1, "c": 6, "s": 4, "q": 4, "t": 2, "a": 7, "z": 0}


def normalize_path(d: str) -> str:
    out = []
    i, n = 0, len(d)
    cmd = None
    params = []

    def skip():
        nonlocal i
        while i < n and (d[i].isspace() or d[i] == ","):
            i += 1

    def read_num():
        nonlocal i
        m = re.compile(NUM).match(d, i)
        if not m:
            raise ValueError(f"bad number at {i}: {d[i:i+20]!r}")
        i = m.end()
        return m.group(0)

    while True:
        skip()
        if i >= n:
            break
        ch = d[i]
        if ch.isalpha():
            cmd = ch
            i += 1
            out.append(cmd)
            if cmd.lower() == "z":
                continue
            continue
        if cmd is None:
            raise ValueError("path without command")
        k = ARITY[cmd.lower()]
        vals = []
        for j in range(k):
            skip()
            if cmd.lower() == "a" and j in (3, 4):
                vals.append(d[i])  # 圆弧标志位只有一个字符
                i += 1
            else:
                vals.append(read_num())
        out.append(" ".join(vals))
        # 同一命令后续的隐式重复：m 之后按 l 处理
        if cmd == "m":
            cmd = "l"
        elif cmd == "M":
            cmd = "L"
    return " ".join(out)


def fix_svg(svg: str) -> str:
    svg = re.sub(r"<!--.*?-->", "", svg, flags=re.S)
    svg = re.sub(r'\sd="([^"]+)"', lambda m: ' d="' + normalize_path(m.group(1)) + '"', svg)
    return svg.replace("currentColor", "#000000").strip()


def imageset(folder: str, name: str, svg: str, template: bool):
    d = os.path.join(folder, f"{name}.imageset")
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, f"{name}.svg"), "w") as f:
        f.write(svg)
    with open(os.path.join(d, "Contents.json"), "w") as f:
        json.dump({
            "images": [{"filename": f"{name}.svg", "idiom": "universal"}],
            "info": {"author": "xcode", "version": 1},
            "properties": {
                "preserves-vector-representation": True,
                "template-rendering-intent": "template" if template else "original",
            },
        }, f, indent=2)


def group(name: str) -> str:
    d = os.path.join(ASSETS, name)
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, "Contents.json"), "w") as f:
        json.dump({"info": {"author": "xcode", "version": 1}, "properties": {"provides-namespace": False}}, f)
    return d


def main():
    upstream, lucide = sys.argv[1], sys.argv[2]
    distro_dir = group("Distro")
    for fn in sorted(os.listdir(os.path.join(upstream, "public", "distro"))):
        name = fn[:-4]
        svg = fix_svg(open(os.path.join(upstream, "public", "distro", fn)).read())
        imageset(distro_dir, f"distro-{name}", svg, template=(name != "h3c"))
    icon_dir = group("Lucide")
    for name in LUCIDE:
        path = os.path.join(lucide, "icons", f"{name}.svg")
        svg = fix_svg(open(path).read())
        svg = re.sub(r'\sclass="[^"]*"', "", svg)
        imageset(icon_dir, f"lucide-{name}", svg, template=True)
    print(f"distro + {len(LUCIDE)} lucide icons")


if __name__ == "__main__":
    main()
