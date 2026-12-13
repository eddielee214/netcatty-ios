# Netcatty iOS

<img src="NetcattyIOS/Assets.xcassets/AppIcon.appiconset/icon.png" width="96" align="right" alt="Netcatty iOS 图标">

[Netcatty](https://github.com/binaricat/Netcatty) 的 iOS 原生版本(SwiftUI)。界面按桌面版 1:1 移植，主机筛选排序、命令联想、云同步合并等逻辑直接运行桌面版的原代码，和电脑上用起来是同一套东西。

通过 Google Drive 和桌面版 Netcatty 双向同步主机、分组、密钥、身份、已知主机和设置。

![主机管理](docs/images/01-hosts.png)

![树形视图与主机详情](docs/images/02-tree.png)

![终端命令联想](docs/images/03-terminal.png)

## 功能

- **主机管理**：网格 / 列表 / 树形三种视图，置顶、最近连接、分组、标签筛选、7 种排序、拼音搜索；多选后批量连接、移动、删除；长按菜单(连接、SFTP、编辑、复制、复制账密、置顶、删除)。筛选排序、分组默认值继承、删除时清理跳板机引用都跑桌面版原代码
- **侧栏**：和桌面版相同的 8 个分区，可隐藏、调整顺序
- **主机详情**：和桌面版同款的分区表单(通用、地址、端口与凭据、备注、设备类型、会话保活、启动命令)
- **SSH 终端**：多会话标签，[SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) 渲染；自制快捷键栏(esc / tab / ctrl / alt / 方向键等)；首次连接校验主机指纹
- **命令联想**：桌面版的补全引擎原样运行在 JavaScriptCore 里，支持历史命令、子命令和参数(内置 700+ 个命令说明，带中文描述)、远程路径
- **登录方式**：密码、ed25519 / ECDSA / RSA 私钥(OpenSSH 格式)、身份
- **SFTP**：浏览、上传、下载 / 分享、预览、重命名、删除、新建文件夹、编辑文本文件
- **云同步**：Google Drive，和桌面版用同一个账号、同一个主密码。合并逻辑直接复用桌面版的 CRDT 代码，冲突处理与桌面版完全一致
- **设置**：主题、强调色、终端设置和桌面版是同一份配置，会同步到电脑

## 复用桌面版代码的方式

桌面版是 Electron + React。iOS 版不套 WebView，而是把和界面无关的 TypeScript 逻辑用 esbuild 打成 JS，放进 App 用 JavaScriptCore 运行，界面用 SwiftUI 照着桌面版的组件重写：

| 打包脚本 | 产物 | 内容 |
|---|---|---|
| `tools/sync-core` | `sync-core.js` | 同步文件解析、CRDT 合并 |
| `tools/autocomplete-core` | `autocomplete-core.js`、`fig-specs.bin` | 终端命令联想(`useTerminalAutocomplete` 和命令说明库) |
| `tools/ui-core` | `ui-core.js`、`i18n-zh-CN.json` | 主机列表筛选排序、分组树、快速连接解析、侧栏配置、界面文案 |

桌面版和手机不适配的地方、以及手机上的改法，记在 [docs/移植对照表.md](docs/移植对照表.md)。

## 构建

1. `tools/extract-google-oauth.sh <桌面版安装目录>/resources/app.asar`：生成 `NetcattyIOS/Sync/GoogleOAuthSecrets.swift`(不进仓库)。必须和桌面版用同一个 OAuth 客户端，才能读到桌面版放在 Drive appDataFolder 里的同步文件。
2. 升级桌面版后，重新运行上面三个打包脚本。
3. 用 Xcode 打开 `NetcattyIOS.xcodeproj` 编译(iOS 18+)。

## 已知限制

- RSA 私钥登录用的是 ssh-rsa(SHA-1)签名，OpenSSH 8.8 以后的服务器默认拒绝，建议改用 ed25519
- 暂不支持：键盘交互式 / MFA 登录、跳板机、代理、端口转发、Telnet / Mosh / 串口 / RDP / VNC
- 代理、端口转发、脚本、笔记、日志几个分区还在移植中

## 许可证

GPL-3.0，与 Netcatty 相同。
