#!/usr/bin/env bash
# 把桌面版 Netcatty(固定 tag)的终端自动补全打包成 NetcattyIOS/Resources/autocomplete-core.js，
# 并按桌面版的规则把 @withfig/autocomplete 命令规范预先转成 JSON(NetcattyIOS/Resources/fig-specs.bin + fig-specs-index.json)。
set -euo pipefail
TAG="${TAG:-v1.2.3}"
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CACHE="${CACHE:-$HOME/.cache/netcatty-ios}"
FIGCACHE="${FIGCACHE:-/mnt/wtg/netcatty-ios-cache/fig}"
UP="$CACHE/upstream-$TAG"
[[ -d $UP ]] || git clone -q --depth 1 --branch "$TAG" https://github.com/binaricat/Netcatty.git "$UP"
mkdir -p "$UP/ios-autocomplete-core"
cp "$HERE"/entry.ts "$HERE"/react-shim.ts "$HERE"/stub-*.ts "$UP/ios-autocomplete-core/" 2>/dev/null || cp "$HERE"/entry.ts "$HERE"/react-shim.ts "$UP/ios-autocomplete-core/"
npx --yes esbuild@0.25.10 "$UP/ios-autocomplete-core/entry.ts" --bundle --format=iife --platform=neutral \
  --target=es2020 --log-level=warning --log-override:empty-import-meta=silent --legal-comments=none --minify-syntax \
  --alias:react="$UP/ios-autocomplete-core/react-shim.ts" \
  --alias:@eslint-community/regexpp="$UP/ios-autocomplete-core/stub-plugin-regex.ts" --alias:re2js="$UP/ios-autocomplete-core/stub-plugin-regex.ts" \
  --banner:js="/* autocomplete-core.js — built from binaricat/Netcatty $TAG (GPL-3.0) by tools/autocomplete-core/build.sh */" \
  --outfile="$ROOT/NetcattyIOS/Resources/autocomplete-core.js"
echo "OK: autocomplete-core.js ($(wc -c < "$ROOT/NetcattyIOS/Resources/autocomplete-core.js") bytes)"

# Fig 规范：版本取桌面版 package-lock 锁定的版本
V=$(grep -A2 '"node_modules/@withfig/autocomplete"' "$UP/package-lock.json" | grep '"version"' | sed 's/.*"\([0-9.]*\)".*/\1/')
mkdir -p "$FIGCACHE"
if [[ ! -d "$FIGCACHE/pkg-$V/package/build" ]]; then
  (cd "$FIGCACHE" && npm pack "@withfig/autocomplete@$V" --silent >/dev/null && mkdir -p "pkg-$V" && tar xzf "withfig-autocomplete-$V.tgz" -C "pkg-$V")
fi
# 桌面版 electron/specs 里的覆盖规范会 require ../../node_modules/@withfig/autocomplete
mkdir -p "$UP/node_modules/@withfig"
ln -sfn "$FIGCACHE/pkg-$V/package" "$UP/node_modules/@withfig/autocomplete"
node "$HERE/gen-fig.mjs" "$FIGCACHE/pkg-$V/package/build" "$UP/electron" "$ROOT/NetcattyIOS/Resources"
