// 把桌面版 Netcatty 的终端自动补全(useTerminalAutocomplete + 补全引擎 + 提示符识别 + Fig 规范 + 历史记录)
// 原样跑在 iOS 的 JavaScriptCore 里。iOS 只提供：终端缓冲区读取、计时器、存储、SSH 列目录、Fig 规范文件。
// 由 tools/autocomplete-core/build.sh 打包成 NetcattyIOS/Resources/autocomplete-core.js。
import { HookHost } from "./react-shim";
import { useTerminalAutocomplete, type AutocompleteSettings } from "../components/terminal/autocomplete/useTerminalAutocomplete";
import { provideTerminalCompletions } from "../components/terminal/autocomplete/terminalCompletionProviders";
import { recordCommand, clearHistory } from "../application/state/commandHistoryStore";
import { resolveTerminalAutocompleteSettings } from "../components/terminal/autocomplete/terminalAutocompleteSettings";
import { classifyDistroId, resolveHostOs } from "../domain/host";
import { clampAutocompletePopupGeometry, computeAutocompletePopupPlacement, resolveAutocompleteClampViewport } from "../components/terminal/autocomplete/terminalAutocompleteLayout";
import { detectPrompt } from "../components/terminal/autocomplete/promptDetector";

declare const __host: {
  log(msg: string): void;
  storageGet(key: string): string | null;
  storageSet(key: string, value: string): void;
  storageRemove(key: string): void;
  setTimer(id: number, ms: number): void;
  clearTimer(id: number): void;
  figList(os: string): string;
  figLoad(name: string, os: string): string;
  listDir(sessionId: string, path: string, foldersOnly: boolean, prefix: string, limit: number, reqId: number): void;
  term(sessionId: string, op: string, a?: number, b?: number, c?: number): any;
  state(sessionId: string, json: string): void;
  write(sessionId: string, text: string): void;
  command(sessionId: string, text: string): void;
};

// ---- 浏览器环境补齐 ----
const g = globalThis as any;
g.window = g;
g.self = g;
g.console = { log: (...a: unknown[]) => __host.log(a.map(String).join(" ")), warn: (...a: unknown[]) => __host.log("[warn] " + a.map(String).join(" ")), error: (...a: unknown[]) => __host.log("[error] " + a.map(String).join(" ")), info() {}, debug() {} };
const timers = new Map<number, { fn: (...a: unknown[]) => void; args: unknown[]; interval?: number }>();
let timerSeq = 0;
g.setTimeout = (fn: (...a: unknown[]) => void, ms = 0, ...args: unknown[]) => { const id = ++timerSeq; timers.set(id, { fn, args }); __host.setTimer(id, Math.max(0, Number(ms) || 0)); return id; };
g.setInterval = (fn: (...a: unknown[]) => void, ms = 0, ...args: unknown[]) => { const id = ++timerSeq; timers.set(id, { fn, args, interval: Math.max(1, Number(ms) || 0) }); __host.setTimer(id, Math.max(1, Number(ms) || 0)); return id; };
g.clearTimeout = g.clearInterval = (id: number) => { if (timers.delete(id)) __host.clearTimer(id); };
g.__ncFireTimer = (id: number) => {
  const t = timers.get(id);
  if (!t) return;
  if (t.interval) __host.setTimer(id, t.interval); else timers.delete(id);
  try { t.fn(...t.args); } catch (e) { console.error(String(e)); }
  publishAll();
};
g.queueMicrotask ??= (fn: () => void) => { Promise.resolve().then(fn); };
g.performance ??= { now: () => Date.now() };
g.requestAnimationFrame ??= (fn: (t: number) => void) => g.setTimeout(() => fn(Date.now()), 16);
g.cancelAnimationFrame ??= (id: number) => g.clearTimeout(id);
if (!g.AbortController) {
  class Signal { aborted = false; reason: unknown; private ls: (() => void)[] = []; onabort: (() => void) | null = null;
    addEventListener(_: string, fn: () => void) { this.ls.push(fn); } removeEventListener(_: string, fn: () => void) { this.ls = this.ls.filter((f) => f !== fn); }
    throwIfAborted() { if (this.aborted) throw this.reason; }
    _abort(r: unknown) { if (this.aborted) return; this.aborted = true; this.reason = r; this.onabort?.(); this.ls.forEach((f) => f()); } }
  g.AbortController = class { signal = new Signal(); abort(r?: unknown) { this.signal._abort(r ?? new Error("Aborted")); } };
}
g.localStorage = {
  getItem: (k: string) => __host.storageGet(k),
  setItem: (k: string, v: string) => __host.storageSet(k, String(v)),
  removeItem: (k: string) => __host.storageRemove(k),
  clear() {}, key: () => null, length: 0,
};
g.addEventListener ??= () => {};
g.removeEventListener ??= () => {};
g.dispatchEvent ??= () => true;
// 幽灵文本(GhostTextAddon)用到的最小 DOM：元素只记录 style / textContent，位置由 Swift 读取后原生绘制
function fakeElement(tag: string): any {
  return { tagName: tag.toUpperCase(), style: {} as Record<string, string>, textContent: "", className: "", children: [] as unknown[],
    appendChild(c: unknown) { this.children.push(c); return c; }, removeChild() {}, remove() {}, setAttribute() {}, getAttribute: () => null,
    addEventListener() {}, removeEventListener() {}, querySelector: () => null, classList: { add() {}, remove() {}, contains: () => false, toggle() {} },
    getBoundingClientRect: () => ({ left: 0, top: 0, right: 0, bottom: 0, width: 0, height: 0, x: 0, y: 0 }), offsetWidth: 0, offsetHeight: 0 };
}
g.document = { createElement: fakeElement, body: fakeElement("body"), addEventListener() {}, removeEventListener() {}, activeElement: null };
g.innerWidth = 400;
g.innerHeight = 800;

// ---- Fig 规范和远程列目录(对应桌面版 preload 的 window.netcatty) ----
const pendingDirs = new Map<number, (r: unknown) => void>();
let dirSeq = 0;
g.__ncResolveDir = (reqId: number, json: string) => {
  const fn = pendingDirs.get(reqId);
  pendingDirs.delete(reqId);
  fn?.(JSON.parse(json));
  Promise.resolve().then(() => Promise.resolve()).then(publishAll);
};
g.netcatty = {
  listFigSpecs: async (os?: string) => JSON.parse(__host.figList(os || "linux")),
  loadFigSpec: async (name: string, os?: string) => { const t = __host.figLoad(name, os || "linux"); return t ? JSON.parse(t) : null; },
  listAutocompleteRemoteDir: (sessionId: string, dirPath: string, foldersOnly: boolean, filterPrefix?: string, limit?: number) =>
    new Promise((resolve) => {
      const id = ++dirSeq;
      pendingDirs.set(id, resolve);
      __host.listDir(sessionId, dirPath, !!foldersOnly, filterPrefix || "", limit || 100, id);
    }),
};

// ---- 用 SwiftTerm 缓冲区模拟 xterm.js 的 Terminal(只实现补全代码用到的部分) ----
function makeTerm(sid: string) {
  const T = (op: string, a?: number, b?: number, c?: number) => __host.term(sid, op, a, b, c);
  const renderListeners = new Set<(e: unknown) => void>();
  const resizeListeners = new Set<(e: unknown) => void>();
  const line = (y: number) => {
    if (!T("hasLine", y)) return undefined;
    return {
      get isWrapped() { return !!T("isWrapped", y); },
      get length() { return T("cols"); },
      translateToString(trimRight?: boolean, start?: number, end?: number) { return String(T("lineText", y, trimRight ? 1 : 0, (start ?? 0) * 1000000 + Math.min(end ?? 99999, 99999))); },
      getCell(x: number) {
        const info = T("cell", y, x);
        if (!info) return undefined;
        return { getChars: () => info.chars as string, getWidth: () => info.width as number, getCode: () => (info.chars ? info.chars.codePointAt(0) : 0) };
      },
    };
  };
  const buffer = {
    get cursorX() { return T("cursorX"); },
    get cursorY() { return T("cursorY"); },
    get baseY() { return T("baseY"); },
    get viewportY() { return T("viewportY"); },
    get length() { return T("length"); },
    get type() { return T("alternate") ? "alternate" : "normal"; },
    getLine: line,
  };
  const screenEl = { appendChild() {}, getBoundingClientRect: () => ({ left: 0, top: 0, right: T("width"), bottom: T("height"), width: T("width"), height: T("height"), x: 0, y: 0 }) };
  const element = { closest: () => null, querySelector: () => screenEl, getBoundingClientRect: screenEl.getBoundingClientRect, appendChild() {}, contains: () => true, ownerDocument: null };
  const term = {
    get rows() { return T("rows"); },
    get cols() { return T("cols"); },
    options: { get fontSize() { return T("fontSize"); }, fontFamily: "monospace" },
    element,
    buffer: { get active() { return buffer; }, get normal() { return buffer; } },
    _core: { _renderService: { hasRenderer: () => true, get dimensions() { return { css: { cell: { width: T("cellWidth"), height: T("cellHeight") } } }; } } },
    onRender: (fn: (e: unknown) => void) => { renderListeners.add(fn); return { dispose: () => renderListeners.delete(fn) }; },
    onResize: (fn: (e: unknown) => void) => { resizeListeners.add(fn); return { dispose: () => resizeListeners.delete(fn) }; },
    onScroll: () => ({ dispose() {} }),
    onData: () => ({ dispose() {} }),
    refresh() {},
    registerDecoration: () => undefined,
    registerMarker: () => undefined,
    loadAddon() {},
  };
  return { term, element, fireRender: () => renderListeners.forEach((f) => f({ start: 0, end: T("rows") - 1 })), fireResize: () => resizeListeners.forEach((f) => f({ cols: T("cols"), rows: T("rows") })) };
}

// iOS 传入：主机记录(同步格式)和同步过来的 settings.terminalSettings；系统类型和补全设置按桌面版 Terminal.tsx 的方式算
type RawOpts = { host: any; terminalSettings?: any; snippets?: unknown[]; locale?: string };
type Opts = { hostId: string; hostOs: "linux" | "macos" | "windows"; hostGroup?: string; settings?: Partial<AutocompleteSettings>; snippets?: unknown[]; locale?: string };
function resolveOpts(raw: RawOpts): Opts {
  const host = raw.host ?? {};
  const os = resolveHostOs(host);
  return {
    hostId: host.id,
    hostGroup: host.group,
    hostOs: os === "windows" || os === "macos" ? os : "linux",
    settings: resolveTerminalAutocompleteSettings({
      protocol: "ssh",
      terminalSettings: raw.terminalSettings ?? undefined,
      systemUnknown: os === "unknown",
      isNetworkDevice: host.deviceType === "network" || classifyDistroId(host.distro) === "network-device",
    }),
    snippets: raw.snippets ?? [],
    locale: raw.locale,
  };
}
type Instance = { host: HookHost<any, any>; fake: ReturnType<typeof makeTerm>; opts: Opts; lastJSON: string };
const instances = new Map<string, Instance>();
function publishAll() { for (const [sid, inst] of instances) publish(sid, inst); }

function ghostOf(addon: any) {
  const el = addon?.ghostElement, hint = addon?.hintElement;
  const px = (v?: string) => (v ? parseFloat(v) : 0);
  return {
    ghost: el && el.style.display !== "none" && el.textContent ? { text: el.textContent, left: px(el.style.left), top: px(el.style.top) } : null,
    hint: hint && hint.style.display !== "none" && hint.textContent ? { text: hint.textContent, left: px(hint.style.left), top: px(hint.style.top) } : null,
  };
}

function publish(sid: string, inst: Instance) {
  const s = inst.host.result?.state;
  if (!s) return;
  const json = JSON.stringify({
    ...ghostOf(inst.host.result?.ghostTextAddon),
    popupVisible: !!s.popupVisible,
    selectedIndex: s.selectedIndex,
    expandUpward: !!s.expandUpward,
    anchor: s.popupAnchorViewport ?? null,
    subDirFocusLevel: s.subDirFocusLevel ?? -1,
    suggestions: (s.suggestions ?? []).map((x: any) => ({ text: x.text, displayText: x.displayText, description: x.description ?? null, source: x.source, fileType: x.fileType ?? null, frequency: x.frequency ?? null })),
    subDirPanels: (s.subDirPanels ?? []).map((p: any) => ({ ...p })),
  });
  if (json === inst.lastJSON) return;
  inst.lastJSON = json;
  __host.state(sid, json);
}

function props(sid: string, inst: { fake: ReturnType<typeof makeTerm>; opts: Opts }) {
  const o = inst.opts;
  return {
    termRef: { current: inst.fake.term },
    containerRef: { current: inst.fake.element },
    sessionId: sid,
    hostId: o.hostId,
    hostGroup: o.hostGroup,
    hostOs: o.hostOs,
    settings: o.settings,
    protocol: "ssh",
    getCwd: () => (__host.term(sid, "cwd") as string) || undefined,
    snippets: o.snippets ?? [],
    sensitiveInputActiveRef: { current: false },
    onAcceptText: (text: string) => __host.write(sid, text),
    provideCompletions: (input: string, options: any) => provideTerminalCompletions(null, {
      input,
      session: { sessionId: sid, hostId: o.hostId, protocol: "ssh", status: "connected", ...(options.cwd ? { cwd: options.cwd } : {}) },
      hostOs: o.hostOs,
      hostGroup: o.hostGroup,
      cwdSource: options.cwdSource,
      snippets: options.snippets,
      showSnippets: options.showSnippets ?? o.settings?.showSnippets,
      maximum: options.maxResults ?? 15,
      historyScope: options.historyScope ?? o.settings?.historyScope,
      signal: options.signal,
      onLatePathSuggestions: options.onLatePathSuggestions,
      locale: o.locale ?? "zh-CN",
    } as any),
  };
}

function keyEvent(json: string) {
  const e = JSON.parse(json);
  return { type: "keydown", key: e.key, code: e.code ?? "", ctrlKey: !!e.ctrl, shiftKey: !!e.shift, altKey: !!e.alt, metaKey: !!e.meta, isComposing: false, repeat: false,
    defaultPrevented: false, preventDefault() { (this as any).defaultPrevented = true; }, stopPropagation() {}, stopImmediatePropagation() {} };
}

const api = {
  create(sid: string, optsJSON: string) {
    const fake = makeTerm(sid);
    const inst = { fake, opts: resolveOpts(JSON.parse(optsJSON)), lastJSON: "" } as Instance;
    inst.host = new HookHost(useTerminalAutocomplete as any, props(sid, inst), () => publish(sid, inst));
    instances.set(sid, inst);
    inst.host.render();
  },
  update(sid: string, optsJSON: string) {
    const inst = instances.get(sid);
    if (!inst) return;
    inst.opts = resolveOpts(JSON.parse(optsJSON));
    inst.host.props = props(sid, inst);
    inst.host.render();
  },
  input(sid: string, data: string) {
    const inst = instances.get(sid);
    if (!inst) return;
    // 回车：用桌面版的提示符识别取出这一行命令，告诉 iOS(识别 claude 等编程 Agent)
    if (data.includes("\r")) {
      try { const p = detectPrompt(inst.fake.term as any); if (p.isAtPrompt && p.userInput.trim()) __host.command(sid, p.userInput.trim()); } catch { /* ignore */ }
    }
    inst.host.result.handleInput(data);
  },
  key(sid: string, json: string): boolean {
    const inst = instances.get(sid);
    if (!inst) return true;
    return inst.host.result.handleKeyEvent(keyEvent(json));
  },
  select(sid: string, index: number) {
    const inst = instances.get(sid);
    const s = inst?.host.result.state;
    const item = s?.suggestions?.[index];
    if (item) inst!.host.result.selectSuggestion(item);
  },
  // AutocompletePopup.tsx 里的定位计算(常量和桌面版一致)，measured 为 Swift 量出来的弹窗实际大小
  layout(sid: string, json: string): string {
    const inst = instances.get(sid);
    const s = inst?.host.result.state;
    if (!inst || !s) return "null";
    const m = JSON.parse(json) as { width?: number; height?: number; maxHeight?: number };
    const suggestions = s.suggestions ?? [];
    const subDirPanels = s.subDirPanels ?? [];
    const maxHeight = m.maxHeight ?? 240;
    const viewportPadding = 8, anchorGap = 8;
    g.innerWidth = __host.term(sid, "width"); g.innerHeight = __host.term(sid, "height");
    const clampViewport = resolveAutocompleteClampViewport(inst.fake.element as any);
    const availableWidth = Math.max(0, clampViewport.width - viewportPadding * 2);
    const setMayShowDetailPanel = suggestions.some((x: any) => x.source !== "path" && Boolean(x.description && x.description.length > 0));
    const estimatedPopupHeight = Math.min(maxHeight, suggestions.length * 28 + 8);
    const estimatedDetailHeight = setMayShowDetailPanel ? 96 : 0;
    const FLEX_GAP = 4, MAIN_LIST_MAX_WIDTH = 400, SUBDIR_PANEL_MAX_WIDTH = 240, DETAIL_PANEL_MAX_WIDTH = 280;
    const totalWidth = MAIN_LIST_MAX_WIDTH + subDirPanels.length * (FLEX_GAP + SUBDIR_PANEL_MAX_WIDTH) + (setMayShowDetailPanel ? FLEX_GAP + DETAIL_PANEL_MAX_WIDTH : 0);
    const clampWidth = MAIN_LIST_MAX_WIDTH + subDirPanels.length * (FLEX_GAP + SUBDIR_PANEL_MAX_WIDTH);
    const a = s.popupAnchorViewport ?? { left: 0, top: 0, bottom: 0 };
    const placement = computeAutocompletePopupPlacement({
      anchorTop: a.top, anchorBottom: a.bottom, anchorLeft: a.left,
      viewportWidth: clampViewport.width, viewportHeight: clampViewport.height, clampViewport,
      desiredHeight: Math.max(estimatedPopupHeight, estimatedDetailHeight), totalWidth, clampWidth, maxHeight,
      anchorGap, viewportPadding, expandUpwardHint: !!s.expandUpward, forceExpandUpward: !!s.expandUpward,
    });
    const fin = m.width && m.height
      ? clampAutocompletePopupGeometry({ left: placement.left, top: placement.top, width: m.width, height: m.height, clampViewport, viewportPadding })
      : { left: placement.left, top: placement.top };
    const longest = suggestions.reduce((mx: number, x: any) => Math.max(mx, x.displayText.length), 0);
    return JSON.stringify({
      left: fin.left, top: fin.top, renderUpward: placement.renderUpward, maxHeight: placement.maxHeight,
      detailPanelHeight: Math.max(0, Math.min(96, placement.maxHeight)),
      availableWidth, setMayShowDetailPanel,
      commandColumnWidth: Math.max(52, Math.min(150, longest * 7 + 12, availableWidth * 0.42)),
    });
  },
  repositionPopup(sid: string) { instances.get(sid)?.host.result.repositionPopup(); },
  rendered(sid: string) { instances.get(sid)?.fake.fireRender(); },
  resized(sid: string) { instances.get(sid)?.fake.fireResize(); instances.get(sid)?.host.result.repositionPopup(); },
  close(sid: string) { instances.get(sid)?.host.result.closePopup(); },
  dispose(sid: string) { const i = instances.get(sid); instances.delete(sid); i?.host.result.dispose(); i?.host.dispose(); },
  recordCommand(cmd: string, hostId: string, os: string) { recordCommand(cmd, hostId, os as any); },
  clearHistory(hostId?: string) { clearHistory(hostId); },
};
// 每次外部调用后都同步一次状态(幽灵文本不经过 React 状态，也要推给 Swift)
g.NetcattyAutocomplete = Object.fromEntries(Object.entries(api).map(([k, fn]) => [k, (...a: unknown[]) => {
  try { return (fn as (...x: unknown[]) => unknown)(...a); }
  catch (e) { console.error(k + ": " + String((e as Error)?.stack ?? e)); return undefined; }
  finally { Promise.resolve().then(publishAll); }
}]));
