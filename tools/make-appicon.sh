#!/bin/bash
# 用桌面版 public/icon.png 生成 iOS 图标：裁掉透明圆角、去掉外圈描边(iOS 自己会切圆角)，铺满 1024×1024 不透明
# 用法：tools/make-appicon.sh <桌面版源码目录>
set -e
UP=${1:?桌面版源码目录}
OUT="$(dirname "$0")/../NetcattyIOS/Assets.xcassets/AppIcon.appiconset/icon.png"
convert "$UP/public/icon.png" -crop 902x902+61+61 +repage -background '#002551' -flatten -alpha off \
  -fill none -stroke '#002551' -strokewidth 18 -draw "roundrectangle 4.4,4.4 897.6,897.6 198,198" \
  -resize 1024x1024 -define png:color-type=2 "$OUT"
echo "OK: $OUT"
