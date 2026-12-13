// 打包桌面版界面逻辑 → NetcattyIOS/Resources/ui-core.js；导出桌面版中文文案(缺的用英文补) → NetcattyIOS/Resources/i18n-zh-CN.json
// 用法：node tools/ui-core/build.mjs <桌面版源码目录> <esbuild 所在 node_modules 的上级目录>
import fs from "fs"; import path from "path"; import { createRequire } from "module"; import { fileURLToPath } from "url";
const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, "../..");
const [,, up, esbuildHome] = process.argv;
const require = createRequire(path.join(esbuildHome, "package.json"));
const esbuild = require("esbuild");

const work = path.join(up, "ios-ui-core");
fs.mkdirSync(work, { recursive: true });
fs.copyFileSync(path.join(here, "entry.ts"), path.join(work, "entry.ts"));
fs.mkdirSync(path.join(up, "autocomplete-core"), { recursive: true });
fs.copyFileSync(path.join(here, "../autocomplete-core/react-shim.ts"), path.join(up, "autocomplete-core/react-shim.ts"));

// HostTreeView.tsx 里的纯函数(可见行计算、排序)：按标记从原文件截取，避免把整个界面组件树打进来
{
  const src = fs.readFileSync(path.join(up, "components/HostTreeView.tsx"), "utf8");
  const a = src.indexOf("type HostTreeSortMode");
  const b = src.indexOf("export function useHostTreeExpandedPaths");
  if (a < 0 || b < 0) throw new Error("HostTreeView.tsx 结构变了，更新截取标记");
  fs.writeFileSync(path.join(up, "components/HostTreeView.logic.ts"),
    `// 自动生成：截取自 components/HostTreeView.tsx\n` +
    `import { compareHostAddresses } from "../domain/hostAddressSort";\n` +
    `import { sortByVaultOrder } from "../domain/vaultOrder";\n` +
    `import type { GroupConfig, GroupNode, Host } from "../types";\n` + src.slice(a, b));
}

// 只要逻辑：界面组件(懒加载的页面)换成空模块
const stubUI = {
  name: "stub-ui",
  setup(b) {
    b.onResolve({ filter: /^react(\/jsx-runtime|\/jsx-dev-runtime)?$/ }, () => ({ path: path.join(up, "autocomplete-core/react-shim.ts") }));
    // 桌面版依赖的第三方包(版本按桌面版 package-lock 安装在 esbuildHome/node_modules)
    b.onResolve({ filter: /^pinyin-pro$/ }, () => ({ path: require.resolve("pinyin-pro") }));
    b.onResolve({ filter: /(^|\/)KnownHostsManager$/ }, () => ({ path: "stub", namespace: "stub" }));
    // 其余第三方包(界面库：lucide-react、radix……)和样式：只运行逻辑用不到，换成万能空对象
    b.onResolve({ filter: /\.css$/ }, () => ({ path: "css", namespace: "stub" }));
    b.onResolve({ filter: /^[^./]/ }, (args) => {
      if (args.path === "pinyin-pro" || /^react(\/|$)/.test(args.path)) return undefined;
      return { path: args.path, namespace: "stub-pkg" };
    });
    b.onLoad({ filter: /.*/, namespace: "stub-pkg" }, () => ({
      contents: "const p = new Proxy(function(){ return null; }, { get(t, k) { if (k === '__esModule') return false; if (k === Symbol.toPrimitive) return () => ''; return p; }, apply() { return null; }, construct() { return p; } }); module.exports = p;",
      loader: "js",
    }));
    b.onLoad({ filter: /.*/, namespace: "stub" }, () => ({ contents: "export default function Stub(){return null}", loader: "js" }));
  },
};

await esbuild.build({
  entryPoints: [path.join(work, "entry.ts")], bundle: true, format: "iife", platform: "neutral", target: "es2020",
  mainFields: ["module", "main"], logLevel: "warning", legalComments: "none", minifySyntax: true,
  jsx: "transform", jsxFactory: "React.createElement", jsxFragment: "React.Fragment",
  plugins: [stubUI],
  banner: { js: "/* ui-core.js — built from binaricat/Netcatty (GPL-3.0) by tools/ui-core/build.mjs */" },
  outfile: path.join(root, "NetcattyIOS/Resources/ui-core.js"),
});
console.log("OK: ui-core.js", fs.statSync(path.join(root, "NetcattyIOS/Resources/ui-core.js")).size);

// 文案
const tmp = path.join(work, "i18n.cjs");
await esbuild.build({
  stdin: { contents: `export { default as zh } from "../application/i18n/locales/zh-CN"; export { default as en } from "../application/i18n/locales/en";`, resolveDir: work, loader: "ts" },
  bundle: true, format: "cjs", platform: "node", logLevel: "warning", outfile: tmp,
});
const { zh, en } = require(tmp);
const merged = { ...en };
for (const [k, v] of Object.entries(zh)) if (v) merged[k] = v;
fs.writeFileSync(path.join(root, "NetcattyIOS/Resources/i18n-zh-CN.json"), JSON.stringify(merged));
console.log("OK: i18n-zh-CN.json", Object.keys(merged).length, "keys");
