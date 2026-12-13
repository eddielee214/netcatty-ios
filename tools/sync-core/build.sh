#!/usr/bin/env bash
# 把桌面版 Netcatty(固定 tag)的同步合并代码打包成 NetcattyIOS/Resources/sync-core.js。
# 升级桌面版后改 TAG 重跑，再按 tools/sync-core/README 的步骤验证。
set -euo pipefail
TAG="${TAG:-v1.2.3}"
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CACHE="${CACHE:-$HOME/.cache/netcatty-ios}"
UP="$CACHE/upstream-$TAG"
[[ -d $UP ]] || git clone -q --depth 1 --branch "$TAG" https://github.com/binaricat/Netcatty.git "$UP"
mkdir -p "$UP/ios-sync-core"
cp "$HERE/entry.ts" "$UP/ios-sync-core/entry.ts"
npx --yes esbuild@0.25.10 "$UP/ios-sync-core/entry.ts" --bundle --format=iife --platform=neutral \
  --target=es2020 --log-level=warning --log-override:empty-import-meta=silent --legal-comments=none \
  --banner:js="/* sync-core.js — built from binaricat/Netcatty $TAG (GPL-3.0) by tools/sync-core/build.sh */" \
  --outfile="$ROOT/NetcattyIOS/Resources/sync-core.js"
echo "OK: $ROOT/NetcattyIOS/Resources/sync-core.js ($(wc -c < "$ROOT/NetcattyIOS/Resources/sync-core.js") bytes, $TAG)"

# 终端主题(和桌面版内置主题一一对应)
cp "$HERE/export-themes.ts" "$UP/ios-sync-core/export-themes.ts"
npx --yes esbuild@0.25.10 "$UP/ios-sync-core/export-themes.ts" --bundle --platform=node --log-level=error \
  --log-override:empty-import-meta=silent --outfile="$CACHE/export-themes.cjs"
node "$CACHE/export-themes.cjs" "$ROOT/NetcattyIOS/Resources/terminal-themes.json"
