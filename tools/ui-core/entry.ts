// 桌面版 Netcatty 的界面逻辑，原样跑在 iOS 的 JavaScriptCore 里(主机列表的筛选/排序/分组/置顶/最近连接、快速连接解析、
// 分组默认值继承、主机副标题、侧栏配置……)。iOS 只负责按桌面版的结构把结果画出来。
// 由 tools/ui-core/build.mjs 打包成 NetcattyIOS/Resources/ui-core.js。
import { HookHost } from "../autocomplete-core/react-shim";
import { useVaultHostCollections } from "../components/vault/useVaultHostCollections";
import { parseQuickConnectInputWithWarnings, isQuickConnectInput } from "../domain/quickConnect";
import { applyGroupDefaults, resolveGroupDefaults } from "../domain/groupConfig";
import { getVaultHostRowSubtitle } from "../domain/localShellHost";
import { getEffectiveHostDistro, getHostAddressForClipboard, resolveTelnetPassword, resolveTelnetPort, resolveTelnetUsername, sanitizeHost } from "../domain/host";
import { sanitizeCredentialValue } from "../domain/credentials";
import { pruneVaultJumpHostReferences } from "../domain/vaultJumpGraph";
import { buildVaultGroupDeletion } from "../domain/vaultGroupDeletion";
import { removeSnippetTargetGroupPaths } from "../domain/hostGroupPathMutations";
import { shouldPromptHostProtocolOnConnect } from "../domain/remoteDesktop";
import * as nav from "../domain/vaultNavConfig";
import { buildVisibleHostTreeItems } from "../components/HostTreeView.logic";
import { ensurePinyinMatcherLoaded, subscribePinyinMatcherReady } from "../domain/searchMatcher";

const g = globalThis as any;
g.window = g;
g.self = g;
g.console ??= { log() {}, warn() {}, error() {}, info() {}, debug() {} };
g.setTimeout ??= (fn: () => void) => { Promise.resolve().then(fn); return 0; };
g.clearTimeout ??= () => {};
g.queueMicrotask ??= (fn: () => void) => { Promise.resolve().then(fn); };
g.localStorage ??= { getItem: () => null, setItem() {}, removeItem() {} };
g.addEventListener ??= () => {};
g.removeEventListener ??= () => {};

type GroupNode = { name: string; path: string; children: Record<string, GroupNode>; hosts: { id: string }[]; totalHostCount?: number };
const ids = (list: { id: string }[] | null | undefined) => (list ?? []).map((h) => h.id);
const nodeJSON = (n: GroupNode): unknown => ({
  name: n.name, path: n.path, totalHostCount: n.totalHostCount ?? n.hosts.length, hostIds: ids(n.hosts),
  children: Object.values(n.children).map(nodeJSON),
});

const api = {
  /** useVaultHostCollections(桌面版 hook 原样运行一次)，返回 id 列表和分组树 */
  hostCollections(json: string): string {
    const o = JSON.parse(json);
    const props = {
      customGroups: o.customGroups ?? [], groupConfigs: o.groupConfigs ?? [], hosts: (o.hosts ?? []).map((h: any) => sanitizeHost(h)),
      knownHosts: o.knownHosts ?? [], onConvertKnownHost() {}, onUpdateHosts() {}, onUpdateKnownHosts() {},
      search: o.search ?? "", selectedGroupPath: o.selectedGroupPath ?? null, selectedTags: o.selectedTags ?? [],
      showOnlyUngroupedHostsInRoot: !!o.showOnlyUngroupedHostsInRoot, showRecentHosts: o.showRecentHosts !== false,
      sortMode: o.sortMode ?? "manual", viewMode: o.viewMode ?? "grid",
    };
    let out = "{}";
    const host = new HookHost(useVaultHostCollections as any, props, (r: any) => {
      out = JSON.stringify({
        pinnedHosts: ids(r.pinnedHosts),
        recentHosts: ids(r.recentHosts),
        displayedHosts: ids(r.displayedHosts),
        visibleDisplayedHosts: ids(r.visibleDisplayedHosts),
        treeViewHosts: ids(r.treeViewHosts),
        groupedDisplayHosts: r.groupedDisplayHosts ? r.groupedDisplayHosts.map((gr: any) => ({ name: gr.name, hostIds: ids(gr.hosts) })) : null,
        displayedGroups: (r.displayedGroups ?? []).map(nodeJSON),
        treeViewGroupTree: (r.treeViewGroupTree ?? []).map(nodeJSON),
        allTags: r.allTags ?? [],
        allGroupPaths: r.allGroupPaths ?? [],
        shouldHideEmptyRootHostsSection: !!r.shouldHideEmptyRootHostsSection,
      });
    });
    host.render();
    host.dispose();
    return out;
  },
  /** HostTreeView 的可见行(展开/排序规则同桌面版)：输入同 hostCollections + expandedPaths */
  hostTreeItems(json: string): string {
    const o = JSON.parse(json);
    const coll = JSON.parse(api.hostCollections(json));
    const byId = new Map<string, any>((o.hosts ?? []).map((h: any) => [h.id, sanitizeHost(h)]));
    const toNode = (n: any): any => ({ name: n.name, path: n.path, totalHostCount: n.totalHostCount, hosts: n.hostIds.map((id: string) => byId.get(id)).filter(Boolean),
      children: Object.fromEntries(n.children.map((c: any) => [c.name, toNode(c)])) });
    const treeHosts = coll.treeViewHosts.map((id: string) => byId.get(id)).filter(Boolean);
    const items = buildVisibleHostTreeItems({
      groupTree: coll.treeViewGroupTree.map(toNode),
      ungroupedHosts: treeHosts.filter((h: any) => !h.group || h.group === ""),
      expandedPaths: new Set(o.expandedPaths ?? []),
      sortMode: o.sortMode ?? "manual",
      groupConfigs: o.groupConfigs ?? [],
    } as any);
    return JSON.stringify(items.map((it: any) => it.kind === "group"
      ? { kind: "group", key: it.key, depth: it.depth, path: it.node.path, name: it.node.name, count: it.node.totalHostCount ?? it.node.hosts.length,
          hasChildren: Object.keys(it.node.children ?? {}).length > 0 || it.node.hosts.length > 0, expanded: (o.expandedPaths ?? []).includes(it.node.path) }
      : { kind: "host", key: it.key, depth: it.depth, hostId: it.host.id }));
  },
  isQuickConnectInput(input: string): boolean { return isQuickConnectInput(input); },
  parseQuickConnect(input: string): string { return JSON.stringify(parseQuickConnectInputWithWarnings(input)); },
  /** 桌面版 handleHostConnect：先套分组默认值 */
  effectiveHost(hostJSON: string, groupConfigsJSON: string, proxyIdsJSON: string): string {
    const host = sanitizeHost(JSON.parse(hostJSON));
    const groupConfigs = JSON.parse(groupConfigsJSON);
    const opts = { validProxyProfileIds: new Set<string>(JSON.parse(proxyIdsJSON)) };
    const effective = host.group ? applyGroupDefaults(host, resolveGroupDefaults(host.group, groupConfigs, opts), opts) : applyGroupDefaults(host, {}, opts);
    return JSON.stringify({ host: effective, promptProtocol: shouldPromptHostProtocolOnConnect(effective as any) });
  },
  /** VaultView.handleCopyCredentials 的逻辑(原样照抄)：返回要复制的文本，没有密码返回 "" */
  copyCredentials(hostJSON: string, groupConfigsJSON: string, proxyIdsJSON: string, identitiesJSON: string): string {
    const host = sanitizeHost(JSON.parse(hostJSON));
    const groupConfigs = JSON.parse(groupConfigsJSON);
    const identities = JSON.parse(identitiesJSON) as any[];
    const proxyProfileIdSet = new Set<string>(JSON.parse(proxyIdsJSON));
    const effective: any = host.group
      ? applyGroupDefaults(host, resolveGroupDefaults(host.group, groupConfigs, { validProxyProfileIds: proxyProfileIdSet }), { validProxyProfileIds: proxyProfileIdSet })
      : applyGroupDefaults(host, {}, { validProxyProfileIds: proxyProfileIdSet });
    const isTelnet = effective.protocol === "telnet";
    const isRdp = effective.protocol === "rdp";
    const isVnc = effective.protocol === "vnc";
    const defaultPort = isTelnet ? 23 : isRdp ? 3389 : isVnc ? 5900 : 22;
    const effectivePort = isTelnet ? resolveTelnetPort(effective) : (effective.port ?? defaultPort);
    let address: string;
    if (effectivePort !== defaultPort) {
      const isIPv6 = effective.hostname.includes(":") && !effective.hostname.startsWith("[");
      const hostname = isIPv6 ? `[${effective.hostname}]` : effective.hostname;
      address = `${hostname}:${effectivePort}`;
    } else {
      address = effective.hostname;
    }
    const identity = effective.identityId ? identities.find((i) => i.id === effective.identityId) : undefined;
    const username = isTelnet ? resolveTelnetUsername(effective) : identity?.username?.trim() || effective.username?.trim();
    const rawPassword = isTelnet ? resolveTelnetPassword(effective) : identity?.password || effective.password;
    const password = sanitizeCredentialValue(rawPassword);
    if (!password) return "";
    return `host: ${address}\nusername: ${username ?? ""}\npassword: ${password}`;
  },
  hostAddressForClipboard(hostJSON: string): string { return getHostAddressForClipboard(JSON.parse(hostJSON)); },
  /** useVaultHostDeletion：删主机时一并清理跳板机引用，返回新的 hosts / groupConfigs */
  deleteHosts(hostsJSON: string, groupConfigsJSON: string, idsJSON: string): string {
    const removed = new Set<string>(JSON.parse(idsJSON));
    const pruned = pruneVaultJumpHostReferences({
      hosts: (JSON.parse(hostsJSON) as any[]).filter((h) => !removed.has(h.id)),
      groupConfigs: JSON.parse(groupConfigsJSON), removedHostIds: removed,
    });
    return JSON.stringify({ hosts: pruned.hosts, groupConfigs: pruned.groupConfigs });
  },
  /** useVaultGroupDeletion 里提交的那一步：删分组(可连主机)、清理跳板机引用、去掉脚本目标里的分组 */
  deleteGroups(stateJSON: string, pathsJSON: string, deleteHosts: boolean, extraHostIdsJSON: string): string {
    const cur = JSON.parse(stateJSON);
    const selectedPaths = JSON.parse(pathsJSON) as string[];
    const additionallyDeletedHostIds = new Set<string>(JSON.parse(extraHostIdsJSON));
    const d = buildVaultGroupDeletion({ selectedPaths, deleteHosts, customGroups: cur.customGroups ?? [], hosts: cur.hosts ?? [],
      groupConfigs: cur.groupConfigs ?? [], managedSources: cur.managedSources ?? [] } as any);
    const nextHosts = d.hosts.filter((h: any) => !additionallyDeletedHostIds.has(h.id));
    const retained = new Set(nextHosts.map((h: any) => h.id));
    const removedHostIds = (cur.hosts ?? []).filter((h: any) => !retained.has(h.id)).map((h: any) => h.id);
    const pruned = pruneVaultJumpHostReferences({ hosts: nextHosts, groupConfigs: d.groupConfigs, removedHostIds });
    return JSON.stringify({ customGroups: d.customGroups, hosts: pruned.hosts, groupConfigs: pruned.groupConfigs,
      snippets: removeSnippetTargetGroupPaths(cur.snippets ?? [], d.selectedRoots) });
  },
  sanitizeHost(hostJSON: string): string { return JSON.stringify(sanitizeHost(JSON.parse(hostJSON))); },
  hostRowSubtitle(hostJSON: string, localFallback: string): string {
    return getVaultHostRowSubtitle(sanitizeHost(JSON.parse(hostJSON)), { localFallback } as any);
  },
  effectiveDistro(hostJSON: string): string { return getEffectiveHostDistro(JSON.parse(hostJSON)) || ""; },
  // 侧栏导航配置(domain/vaultNavConfig.ts)
  navNormalize(json: string): string { return JSON.stringify(nav.normalizeVaultNavConfig(json ? JSON.parse(json) : null, [] as any)); },
  navVisible(json: string): string { return JSON.stringify(nav.getVisibleVaultNavIds(JSON.parse(json))); },
  navManageable(json: string): string { return JSON.stringify(nav.getManageableVaultNavIds(JSON.parse(json))); },
  navCanHide(json: string, id: string): boolean { return nav.canHideVaultNavItem(JSON.parse(json), id as any); },
  navToggle(json: string, id: string): string { return JSON.stringify(nav.toggleVaultNavItemVisibility(JSON.parse(json), id as any)); },
  navMove(json: string, id: string, dir: string, scopeJSON: string): string {
    return JSON.stringify(nav.moveVaultNavItem(JSON.parse(json), id as any, dir as any, JSON.parse(scopeJSON)));
  },
  navReset(): string { return JSON.stringify(nav.resetVaultNavConfig([] as any)); },
  navIsCustom(json: string): boolean { return nav.isCustomVaultNavConfig(JSON.parse(json), [] as any); },
};

g.NetcattyUI = Object.fromEntries(Object.entries(api).map(([k, fn]) => [k, (...a: unknown[]) => {
  try { return (fn as (...x: unknown[]) => unknown)(...a); }
  catch (e) { (g.__host?.log ?? (() => {}))(`${k}: ${String((e as Error)?.stack ?? e)}`); return undefined; }
}]));

// 拼音搜索字典启动时就加载，加载完通知 iOS 重新筛选
ensurePinyinMatcherLoaded();
subscribePinyinMatcherReady(() => { try { g.__host?.pinyinReady?.(); } catch { /* ignore */ } });
