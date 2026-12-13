// 最小的 React hooks 运行时：只为在 JavaScriptCore 里原样运行桌面版的 useTerminalAutocomplete。
// 语义和 React 一致：hooks 按调用顺序存槽；setState 触发重新渲染；effect 在渲染后按依赖变化执行。
type Slot = { value?: unknown; deps?: unknown[]; cleanup?: (() => void) | void; effect?: () => (() => void) | void; pending?: boolean };

export class HookHost<P, R> {
  private slots: Slot[] = [];
  private index = 0;
  private scheduled = false;
  private disposed = false;
  result!: R;
  constructor(private fn: (props: P) => R, public props: P, private onRender: (r: R) => void) {}

  render() {
    if (this.disposed) return;
    this.scheduled = false;
    current = this;
    this.index = 0;
    try {
      this.result = this.fn(this.props);
    } finally {
      current = null;
    }
    // effects：先清理再执行(与 React 一致)
    for (const s of this.slots) {
      if (s.pending && s.effect) {
        s.pending = false;
        if (typeof s.cleanup === "function") s.cleanup();
        s.cleanup = s.effect();
      }
    }
    this.onRender(this.result);
  }

  schedule() {
    if (this.scheduled || this.disposed) return;
    this.scheduled = true;
    Promise.resolve().then(() => this.render());
  }

  dispose() {
    this.disposed = true;
    for (const s of this.slots) if (typeof s.cleanup === "function") s.cleanup();
  }

  slot(): Slot {
    const i = this.index++;
    return (this.slots[i] ??= {});
  }
}

let current: HookHost<any, any> | null = null;
function host(): HookHost<any, any> {
  if (!current) throw new Error("hook called outside render");
  return current;
}
function depsChanged(a?: unknown[], b?: unknown[]) {
  if (!a || !b) return true;
  if (a.length !== b.length) return true;
  for (let i = 0; i < a.length; i++) if (!Object.is(a[i], b[i])) return true;
  return false;
}

export function useState<T>(init: T | (() => T)): [T, (v: T | ((p: T) => T)) => void] {
  const h = host();
  const s = h.slot();
  if (!("value" in s)) {
    const v = typeof init === "function" ? (init as () => T)() : init;
    const setter = (next: T | ((p: T) => T)) => {
      const cur = (s.value as [T, unknown])[0];
      const nv = typeof next === "function" ? (next as (p: T) => T)(cur) : next;
      if (Object.is(nv, cur)) return;
      (s.value as [T, unknown])[0] = nv;
      h.schedule();
    };
    s.value = [v, setter];
  }
  const pair = s.value as [T, (v: T | ((p: T) => T)) => void];
  return [pair[0], pair[1]];
}

export function useRef<T>(init: T): { current: T } {
  const s = host().slot();
  if (!("value" in s)) s.value = { current: init };
  return s.value as { current: T };
}

export function useMemo<T>(fn: () => T, deps?: unknown[]): T {
  const s = host().slot();
  if (!("value" in s) || depsChanged(s.deps, deps)) {
    s.value = fn();
    s.deps = deps;
  }
  return s.value as T;
}

export function useCallback<T>(fn: T, deps?: unknown[]): T {
  return useMemo(() => fn, deps);
}

export function useEffect(effect: () => (() => void) | void, deps?: unknown[]) {
  const s = host().slot();
  if (depsChanged(s.deps, deps)) {
    s.deps = deps;
    s.effect = effect;
    s.pending = true;
  }
}
export const useLayoutEffect = useEffect;
export function startTransition(fn: () => void) { fn(); }

export function useSyncExternalStore<T>(subscribe: (cb: () => void) => () => void, getSnapshot: () => T): T {
  const h = host();
  const value = getSnapshot();
  const s = h.slot();
  if (!("value" in s)) s.value = subscribe(() => h.schedule());
  return value;
}

// 只运行逻辑、不渲染界面：元素创建成普通对象，lazy 组件不加载
export function createElement(type: unknown, props: unknown, ...children: unknown[]) { return { type, props, children }; }
export const Fragment = Symbol.for("react.fragment");
export function jsx(type: unknown, props: unknown) { return { type, props }; }
export const jsxs = jsx;
export function lazy(_load: () => Promise<unknown>) { return function LazyStub() { return null; }; }
export function memo<T>(c: T) { return c; }
export function forwardRef<T>(c: T) { return c; }
export function createContext<T>(defaultValue: T) { return { defaultValue, Provider: () => null, Consumer: () => null }; }
export function useContext<T>(ctx: { defaultValue: T }) { return ctx.defaultValue; }

const React = { useState, useRef, useMemo, useCallback, useEffect, useLayoutEffect, startTransition, useSyncExternalStore,
  createElement, Fragment, lazy, memo, forwardRef, createContext, useContext };
export default React;
