// 模拟：桌面版(原版代码) 生成 v2 云端数据 → iOS syncCycle 拉取并新增主机 → 桌面版合并 iOS 上传的数据。
import { createConvergentSyncStateFromPayload, withConvergentSyncEnvelope, validateConvergentSyncPayload,
  mergeConvergentSyncStates, materializeSyncPayloadFromConvergentState, applyLegacySyncPayload } from '../domain/convergentSync';
import * as fs from 'node:fs';
import * as vm from 'node:vm';

const ctx: Record<string, unknown> = {};
vm.createContext(ctx);
vm.runInContext(fs.readFileSync(process.argv[2], 'utf8'), ctx);
const core = (ctx as any).NetcattySyncCore;
const assert = (c: unknown, m: string) => { if (!c) { console.error('FAIL', m); process.exit(1); } console.log('ok', m); };

async function main() {
const t0 = 1_700_000_000_000;
const desktopPayload: any = {
  hosts: [{ id: 'h1', label: 'web', hostname: '1.2.3.4', port: 22, username: 'root', tags: ['prod'], os: 'linux', group: 'Servers', createdAt: t0 }],
  keys: [{ id: 'k1', label: 'mykey', type: 'ED25519', privateKey: 'PRIV', publicKey: 'PUB', created: t0 }],
  identities: [], snippets: [{ id: 's1', label: 'ls', command: 'ls -la' }], customGroups: ['Servers'],
  settings: { theme: 'dark', terminal: { fontSize: 14 } }, syncedAt: t0,
};
let desktopState = createConvergentSyncStateFromPayload(desktopPayload, 'desktop-A', t0);
const remote1 = withConvergentSyncEnvelope(desktopState, { syncedAt: t0, aiSessions: [{ id: 'ai1', messages: [] }] as any });
assert(validateConvergentSyncPayload({ syncSchemaVersion: 2 }, JSON.parse(JSON.stringify(remote1))), 'desktop envelope valid');

// iOS 第一次同步(本机空)
const r1 = JSON.parse(core.syncCycle(JSON.stringify({ deviceId: 'ios-1', now: t0 + 1000, replica: null, local: null,
  remote: { meta: { syncSchemaVersion: 2 }, payload: remote1 } })));
assert(r1.local.hosts.length === 1 && r1.local.hosts[0].hostname === '1.2.3.4', 'ios pulled host');
assert(r1.local.settings.theme === 'dark', 'ios got settings');
assert(r1.upload === null, 'no upload needed on pure pull');

// iOS 新增一台主机、修改 h1 的端口
const local2 = JSON.parse(JSON.stringify(r1.local));
local2.hosts.push({ id: 'h2', label: 'ios-added', hostname: '5.6.7.8', port: 2222, username: 'ubuntu', tags: [], os: 'linux', createdAt: t0 + 2000 });
local2.hosts[0].port = 2200;
const r2 = JSON.parse(core.syncCycle(JSON.stringify({ deviceId: 'ios-1', now: t0 + 3000, replica: r1.replica, local: local2,
  remote: { meta: { syncSchemaVersion: 2 }, payload: remote1 } })));
assert(r2.upload && r2.upload.convergentSync, 'ios produces upload with envelope');
assert(r2.upload.aiSessions && r2.upload.aiSessions[0].id === 'ai1', 'aiSessions preserved');

// 同时桌面版改了 h1 的 label
const desktopBaseline = materializeSyncPayloadFromConvergentState(desktopState, { syncedAt: t0 });
const desktopEdit = JSON.parse(JSON.stringify(desktopBaseline)); desktopEdit.hosts[0].label = 'web-renamed';
desktopState = applyLegacySyncPayload(desktopState, desktopBaseline, desktopEdit, 'desktop-A', t0 + 2500);

// 桌面版拉取 iOS 上传
const uploaded = JSON.parse(JSON.stringify(r2.upload));
const iosState = validateConvergentSyncPayload({ syncSchemaVersion: 2 }, uploaded)!;
const merged = mergeConvergentSyncStates(desktopState, iosState);
const view = materializeSyncPayloadFromConvergentState(merged, { syncedAt: t0 + 4000 }) as any;
const h1 = view.hosts.find((h: any) => h.id === 'h1'); const h2 = view.hosts.find((h: any) => h.id === 'h2');
assert(h2 && h2.hostname === '5.6.7.8', 'desktop sees ios-added host');
assert(h1.port === 2200 && h1.label === 'web-renamed', 'field-level merge keeps both edits');
assert(view.keys[0].privateKey === 'PRIV', 'keys intact');

// iOS 删除 h2 → 桌面版跟着删
const local3 = JSON.parse(JSON.stringify(r2.local)); local3.hosts = local3.hosts.filter((h: any) => h.id !== 'h2');
const r3 = JSON.parse(core.syncCycle(JSON.stringify({ deviceId: 'ios-1', now: t0 + 5000, replica: r2.replica, local: local3,
  remote: { meta: { syncSchemaVersion: 2 }, payload: withConvergentSyncEnvelope(merged, { syncedAt: t0 + 4000 }) } })));
assert(r3.local.hosts.length === 1 && r3.local.hosts[0].label === 'web-renamed', 'ios got desktop rename, h2 deleted');
const s3 = validateConvergentSyncPayload({ syncSchemaVersion: 2 }, JSON.parse(JSON.stringify(r3.upload)))!;
const view3 = materializeSyncPayloadFromConvergentState(mergeConvergentSyncStates(merged, s3), { syncedAt: 0 }) as any;
assert(!view3.hosts.find((h: any) => h.id === 'h2'), 'desktop sees deletion');

// 云端为空、iOS 先有数据
const r4 = JSON.parse(core.syncCycle(JSON.stringify({ deviceId: 'ios-2', now: t0, replica: null, local: desktopPayload, remote: null })));
assert(r4.upload && r4.upload.hosts.length === 1 && !r4.upload.convergentSync && r4.mode === 'legacy', 'bootstrap upload from ios (legacy format)');

// ---- 旧格式(桌面版没开 v2) ----
const legacyRemote: any = JSON.parse(JSON.stringify(desktopPayload));
const L1 = JSON.parse(core.syncCycle(JSON.stringify({ deviceId: 'ios-3', now: t0 + 100, replica: null, local: null, base: null,
  remote: { meta: {}, payload: legacyRemote } })));
assert(L1.mode === 'legacy' && L1.local.hosts.length === 1 && L1.local.keys[0].privateKey === 'PRIV', 'legacy pull');
assert(L1.local.settings.theme === 'dark', 'legacy settings kept');
const Lloc = JSON.parse(JSON.stringify(L1.local));
Lloc.hosts.push({ id: 'h9', label: 'ios-legacy', hostname: '9.9.9.9', port: 22, username: 'u', tags: [], os: 'linux' });
const L2 = JSON.parse(core.syncCycle(JSON.stringify({ deviceId: 'ios-3', now: t0 + 200, replica: null, local: Lloc, base: L1.base,
  remote: { meta: {}, payload: legacyRemote } })));
assert(L2.upload && L2.upload.hosts.length === 2 && !L2.upload.convergentSync, 'legacy upload adds host');
// 桌面版旧格式合并 iOS 上传(base = 它上次的 legacyRemote，本地改了 h1 label)
const { mergeSyncPayloads } = await import('../domain/syncMerge');
const dLocal = JSON.parse(JSON.stringify(legacyRemote)); dLocal.hosts[0].label = 'desk-renamed';
const dm = mergeSyncPayloads(legacyRemote, dLocal, L2.upload).payload as any;
assert(dm.hosts.length === 2 && dm.hosts.find((h: any) => h.id === 'h1').label === 'desk-renamed', 'desktop legacy merge keeps both');
// iOS 再拉：拿到桌面版改名，删除 h9 也能同步
const L3 = JSON.parse(core.syncCycle(JSON.stringify({ deviceId: 'ios-3', now: t0 + 300, replica: null, local: L2.local, base: L2.base,
  remote: { meta: {}, payload: dm } })));
assert(L3.local.hosts.find((h: any) => h.id === 'h1').label === 'desk-renamed', 'ios sees desktop rename (legacy)');
const L3l = JSON.parse(JSON.stringify(L3.local)); L3l.hosts = L3l.hosts.filter((h: any) => h.id !== 'h9');
const L4 = JSON.parse(core.syncCycle(JSON.stringify({ deviceId: 'ios-3', now: t0 + 400, replica: null, local: L3l, base: L3.base,
  remote: { meta: {}, payload: L3.base } })));
assert(L4.upload && L4.upload.hosts.length === 1, 'legacy delete propagates');
// 本地空 + base 有 → 应被删除保护拦截
let blocked = false;
dm.hosts.push(...[1, 2, 3, 4].map((i) => ({ id: 'x' + i, label: 'x' + i, hostname: '10.0.0.' + i, port: 22, username: 'r', tags: [], os: 'linux' })));
try { core.syncCycle(JSON.stringify({ deviceId: 'ios-3', now: t0 + 500, replica: null, local: { hosts: [], keys: [], snippets: [], customGroups: [] }, base: dm, remote: { meta: {}, payload: dm } })); }
catch (e: any) { blocked = String(e.message || e).includes('SHRINK_BLOCKED'); }
assert(blocked, 'shrink guard blocks wiping');
console.log('ALL PASSED');
}
main();
