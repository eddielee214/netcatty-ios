// 按桌面版 electron/main/registerBridges.cjs 的 loadFigSpec / listFigSpecs 规则，
// 把命令规范预先做 JSON 往返(桌面版经 IPC 传给界面时也是这样)，打成一个 blob + 偏移索引。
import fs from "fs"; import path from "path"; import { pathToFileURL } from "url";
const [,, pkgBuild, electronDir, outDir] = process.argv;
const excluded = (n) => ["aws", "gcloud", "az"].some((p) => n === p || n.startsWith(p + "/"));
const macBundled = new Set(["base64", "date"]);
const index = (await import(pathToFileURL(path.join(pkgBuild, "index.js")).href)).default;
const specDir = path.join(electronDir, "specs");
const jsNames = (d) => { try { return fs.readdirSync(d).filter((f) => f.endsWith(".js")).map((f) => f.slice(0, -3)); } catch { return []; } };
const local = jsNames(specDir), macLocal = jsNames(path.join(specDir, "macos"));
async function load(name, os) {
  const plat = os === "macos" ? path.join(specDir, "macos", name + ".js") : null;
  const loc = path.join(specDir, name + ".js");
  const bundled = path.join(pkgBuild, name + ".js");
  const file = plat && fs.existsSync(plat) ? plat : (!(os === "macos" && macBundled.has(name)) && fs.existsSync(loc)) ? loc : bundled;
  if (!fs.existsSync(file)) return null;
  const mod = await import(pathToFileURL(file).href);
  const spec = mod.default?.default ?? mod.default ?? null;
  return spec ? JSON.stringify(spec) : null;
}
const chunks = []; let offset = 0;
const idx = { linux: { names: [], specs: {} }, macos: { names: [], specs: {} } };
const seen = new Map();
for (const os of ["linux", "macos"]) {
  const names = [...new Set([...index, ...local, ...(os === "macos" ? macLocal : [])])].filter((n) => !excluded(n));
  idx[os].names = names;
  for (const name of names) {
    let json; try { json = await load(name, os); } catch { continue; }
    if (!json) continue;
    let loc = seen.get(json);
    if (!loc) {
      const buf = Buffer.from(json, "utf8");
      loc = [offset, buf.length]; chunks.push(buf); offset += buf.length; seen.set(json, loc);
    }
    idx[os].specs[name] = loc;
  }
}
fs.writeFileSync(path.join(outDir, "fig-specs.bin"), Buffer.concat(chunks));
fs.writeFileSync(path.join(outDir, "fig-specs-index.json"), JSON.stringify(idx));
console.log(`OK: fig-specs.bin ${offset} bytes, linux ${Object.keys(idx.linux.specs).length}, macos ${Object.keys(idx.macos.specs).length}`);
