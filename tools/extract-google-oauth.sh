#!/usr/bin/env bash
# 从桌面版 Netcatty 的 app.asar 里取出 Google OAuth 客户端，生成 NetcattyIOS/Sync/GoogleOAuthSecrets.swift(不进 git)。
# 用法: tools/extract-google-oauth.sh /mnt/d/netcatty/resources/app.asar
set -euo pipefail
asar="${1:?用法: $0 <app.asar>}"
out="$(cd "$(dirname "$0")/.." && pwd)/NetcattyIOS/Sync/GoogleOAuthSecrets.swift"
id=$(grep -a -o '[0-9]\{6,\}-[a-z0-9]\{20,\}\.apps\.googleusercontent\.com' "$asar" | sort -u | head -1)
sec=$(grep -a -o 'GOCSPX-[A-Za-z0-9_-]\{20,\}' "$asar" | sort -u | head -1)
[[ -n $id && -n $sec ]] || { echo "在 $asar 里没找到 Google OAuth 客户端" >&2; exit 1; }
cat > "$out" <<SWIFT
// 本文件不提交到 git(.gitignore)。值取自桌面版 Netcatty 安装包(resources/app.asar)，
// 必须和桌面版是同一个 OAuth 客户端，才能读到它写在 Google Drive appDataFolder 里的同步文件。
// 重新生成：tools/extract-google-oauth.sh <app.asar 路径>
enum GoogleOAuthSecrets {
    static let clientID = "$id"
    static let clientSecret = "$sec"
}
SWIFT
echo "已写入 $out"
