// Netcatty iOS 同步核心：把桌面版的 CRDT 合并代码(domain/convergentSync)打包给 JavaScriptCore 用。
// Swift 负责加解密和网络；这里只做"本地改动 + 远端状态 → 合并后的状态 / 要上传的 payload"。
// 输入输出都是 JSON 字符串，避免 JSValue 和 Swift 之间来回转换对象。
import type { ConvergentSyncStateV2, SyncPayload } from '../domain/sync';
import { mergeSyncPayloads } from '../domain/syncMerge';
import { healPoisonedSecretsForMerge, stripSyncPayloadEncryptedCredentials } from '../domain/credentials';
import { withSyncReliabilityMeta } from '../domain/syncReliability';
import { detectSuspiciousShrink } from '../domain/syncGuards';
import {
  applyLegacySyncPayload,
  cloudSyncPayloadsEqual,
  createConvergentSyncStateFromPayload,
  materializeConvergentSyncState,
  materializeSyncPayloadFromConvergentState,
  mergeConvergentSyncStates,
  stripConvergentSyncEnvelope,
  validateConvergentSyncPayload,
  versionVectorDominates,
  withConvergentSyncEnvelope,
} from '../domain/convergentSync';

interface CycleInput {
  deviceId: string;
  now: number;
  /** 上次同步后本机保存的 CRDT 副本；第一次同步为 null */
  replica: ConvergentSyncStateV2 | null;
  /** 本机当前数据(上次合并结果 + 用户在 iOS 上的改动)，不含 convergentSync 信封 */
  local: SyncPayload | null;
  /** 解密后的远端文件；云端还没有文件时为 null */
  remote: { meta: { syncSchemaVersion?: number }; payload: SyncPayload } | null;
  /** 旧格式(未开启 v2 同步)时：上次同步后云端的内容，作三方合并的 base */
  base?: SyncPayload | null;
  /** 用户确认"删除较多也继续" */
  overrideShrink?: boolean;
}

interface CycleOutput {
  mode: 'v2' | 'legacy';
  replica: ConvergentSyncStateV2 | null;
  base?: SyncPayload | null;
  local: SyncPayload;
  upload: SyncPayload | null;
  conflicts: number;
}

const ENTITY_KEYS = [
  'hosts', 'keys', 'identities', 'proxyProfiles', 'snippets', 'notes',
  'groupConfigs', 'portForwardingRules', 'knownHosts', 'monitorPanels',
] as const;
const STRING_KEYS = ['customGroups', 'snippetPackages', 'noteGroups'] as const;

function emptyPayload(): SyncPayload {
  return { hosts: [], keys: [], identities: [], snippets: [], customGroups: [], syncedAt: 0 } as unknown as SyncPayload;
}

function materialize(state: ConvergentSyncStateV2, now: number): SyncPayload {
  return materializeSyncPayloadFromConvergentState(state, { syncedAt: now });
}

/** 第一次同步、本机已有数据时：把本机独有的条目追加到远端数据上(只增不删)，设置以远端为准 */
function additiveLocal(base: SyncPayload, local: SyncPayload): SyncPayload {
  const out: Record<string, unknown> = { ...base };
  const b = base as unknown as Record<string, unknown>;
  const l = local as unknown as Record<string, unknown>;
  for (const key of ENTITY_KEYS) {
    const baseList = Array.isArray(b[key]) ? (b[key] as Array<{ id?: string }>) : [];
    const localList = Array.isArray(l[key]) ? (l[key] as Array<{ id?: string }>) : [];
    const ids = new Set(baseList.map((item) => item?.id));
    const extra = localList.filter((item) => item?.id && !ids.has(item.id));
    if (extra.length) out[key] = [...baseList, ...extra];
  }
  for (const key of STRING_KEYS) {
    const baseList = Array.isArray(b[key]) ? (b[key] as string[]) : [];
    const localList = Array.isArray(l[key]) ? (l[key] as string[]) : [];
    const extra = localList.filter((item) => !baseList.includes(item));
    if (extra.length) out[key] = [...baseList, ...extra];
  }
  return out as unknown as SyncPayload;
}

function hasEntities(payload: SyncPayload | null): boolean {
  if (!payload) return false;
  const p = payload as unknown as Record<string, unknown>;
  return [...ENTITY_KEYS, ...STRING_KEYS].some((key) => Array.isArray(p[key]) && (p[key] as unknown[]).length > 0);
}

export function syncCycle(inputJson: string): string {
  const input = JSON.parse(inputJson) as CycleInput;
  const { deviceId, now } = input;
  const local = input.local ? stripConvergentSyncEnvelope(input.local) : null;

  let remoteState: ConvergentSyncStateV2 | null = null;
  if (input.remote) {
    remoteState = validateConvergentSyncPayload(input.remote.meta as never, input.remote.payload);
    if (!remoteState) return legacyCycle(input, local);
  } else if (!input.replica) {
    // 云端还没有文件、本机也没用过 v2：按旧格式写，桌面版不管开没开 v2 都能读
    return legacyCycle(input, local);
  }

  let canonical: ConvergentSyncStateV2;
  if (!input.replica) {
    if (remoteState) {
      const remoteMaterialized = materialize(remoteState, now);
      canonical = hasEntities(local)
        ? applyLegacySyncPayload(remoteState, remoteMaterialized, additiveLocal(remoteMaterialized, local!), deviceId, now)
        : remoteState;
    } else {
      canonical = createConvergentSyncStateFromPayload(local ?? emptyPayload(), deviceId, now);
    }
  } else {
    const baseline = materialize(input.replica, now);
    const withLocal = local
      ? applyLegacySyncPayload(input.replica, baseline, local, deviceId, now)
      : input.replica;
    canonical = remoteState ? mergeConvergentSyncStates(withLocal, remoteState) : withLocal;
  }

  const needsUpload = !remoteState || !versionVectorDominates(remoteState.vector, canonical.vector);
  const remotePayload = input.remote?.payload;
  const upload = needsUpload
    ? withConvergentSyncEnvelope(canonical, {
      syncedAt: now,
      ...(remotePayload?.pluginSidecars ? { pluginSidecars: remotePayload.pluginSidecars } : {}),
      ...(remotePayload?.aiSessions !== undefined ? { aiSessions: remotePayload.aiSessions } : {}),
    })
    : null;

  const output: CycleOutput = {
    mode: 'v2',
    replica: canonical,
    local: materialize(canonical, now),
    upload,
    conflicts: materializeConvergentSyncState(canonical).conflicts.length,
  };
  return JSON.stringify(output);
}

/**
 * 旧格式同步(桌面版没开启 v2 时的默认方式)，流程同桌面版 providerSyncMethods.ts：
 * base(上次同步后的云端) + 本机 + 云端 三方合并 → 去掉本机加密凭据 → 写可靠性元数据 → 删除过多时拦截。
 */
function legacyCycle(input: CycleInput, local: SyncPayload | null): string {
  const base = input.base ?? null;
  const mine = local ?? emptyPayload();
  let merged: SyncPayload;
  let conflicts = 0;
  if (input.remote) {
    const remote = stripConvergentSyncEnvelope(input.remote.payload);
    const localHealed = healPoisonedSecretsForMerge(mine, remote, base);
    const remoteHealed = healPoisonedSecretsForMerge(remote, mine, base);
    const result = mergeSyncPayloads(base, localHealed, remoteHealed);
    conflicts = result.hadConflicts ? 1 : 0;
    merged = withSyncReliabilityMeta(stripSyncPayloadEncryptedCredentials(result.payload), base, {
      deviceId: input.deviceId, now: input.now,
    });
    const shrink = detectSuspiciousShrink(merged, base, remoteHealed);
    if (shrink.suspicious && !input.overrideShrink) {
      throw new Error('SHRINK_BLOCKED: 这次同步会删除很多条目，已暂停。确认没问题的话请在设置里点"强制同步"。');
    }
    const upload = cloudSyncPayloadsEqual(merged, remote) ? null : merged;
    const output: CycleOutput = { mode: 'legacy', replica: null, base: upload ?? remote, local: merged, upload, conflicts };
    return JSON.stringify(output);
  }
  merged = withSyncReliabilityMeta(stripSyncPayloadEncryptedCredentials(mine), base, {
    deviceId: input.deviceId, now: input.now,
  });
  const output: CycleOutput = { mode: 'legacy', replica: null, base: merged, local: merged, upload: merged, conflicts };
  return JSON.stringify(output);
}

(globalThis as Record<string, unknown>).NetcattySyncCore = { syncCycle };
