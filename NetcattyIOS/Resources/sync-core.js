/* sync-core.js — built from binaricat/Netcatty v1.2.3 (GPL-3.0) by tools/sync-core/build.sh */
(() => {
  // ../../../root/.cache/netcatty-ios/upstream-v1.2.3/domain/cloudProviderIds.ts
  var BUILTIN_CLOUD_PROVIDERS = [
    "github",
    "google",
    "onedrive",
    "webdav",
    "s3"
  ];
  var BUILTIN_SET = new Set(BUILTIN_CLOUD_PROVIDERS);

  // ../../../root/.cache/netcatty-ios/upstream-v1.2.3/domain/sync.ts
  var import_meta = {};
  function payloadOptsIntoAutoClose(settings) {
    return settings?.autoCloseOnExitDefaultMigrated === true && settings.terminalSettings?.autoCloseOnExit === true;
  }
  function sanitizeHostsForSync(hosts) {
    if (!hosts) return hosts;
    return hosts.map((host) => ({ ...host, lastConnectedAt: void 0 }));
  }
  function withHostsSanitizedForSync(payload) {
    return {
      ...payload,
      hosts: sanitizeHostsForSync(payload.hosts) ?? payload.hosts
    };
  }
  var CLOUD_SYNC_PAYLOAD_ENTITY_KEYS = [
    "hosts",
    "keys",
    "identities",
    "proxyProfiles",
    "snippets",
    "customGroups",
    "snippetPackages",
    "notes",
    "noteGroups",
    "portForwardingRules",
    "browserBookmarks",
    "groupConfigs",
    "monitorPanels",
    "aiSessions"
  ];
  var readBuildEnv = (key) => {
    const env = import_meta.env;
    const value = env?.[key];
    return value && value.trim().length ? value : void 0;
  };
  var SYNC_CONSTANTS = {
    // Encryption
    AES_KEY_LENGTH: 256,
    GCM_IV_LENGTH: 12,
    // bytes
    GCM_TAG_LENGTH: 128,
    // bits
    SALT_LENGTH: 32,
    // bytes
    // PBKDF2
    PBKDF2_ITERATIONS: 6e5,
    // OWASP recommended minimum
    PBKDF2_HASH: "SHA-256",
    // Sync
    SYNC_FILE_NAME: "netcatty-vault.json",
    GIST_DESCRIPTION: "Netcatty Encrypted Vault (DO NOT EDIT MANUALLY)",
    // Auto-sync
    DEFAULT_AUTO_SYNC_INTERVAL: 5,
    // minutes
    MIN_SYNC_INTERVAL: 1,
    // minutes
    MAX_SYNC_INTERVAL: 60,
    // minutes
    // OAuth
    GITHUB_CLIENT_ID: readBuildEnv("VITE_SYNC_GITHUB_CLIENT_ID") || "",
    // Public client ID for Device Flow
    GOOGLE_CLIENT_ID: readBuildEnv("VITE_SYNC_GOOGLE_CLIENT_ID") || "",
    GOOGLE_CLIENT_SECRET: readBuildEnv("VITE_SYNC_GOOGLE_CLIENT_SECRET") || "",
    ONEDRIVE_CLIENT_ID: readBuildEnv("VITE_SYNC_ONEDRIVE_CLIENT_ID") || "",
    // API endpoints
    GITHUB_DEVICE_CODE_URL: "https://github.com/login/device/code",
    GITHUB_ACCESS_TOKEN_URL: "https://github.com/login/oauth/access_token",
    GITHUB_API_BASE: "https://api.github.com",
    GOOGLE_AUTH_URL: "https://accounts.google.com/o/oauth2/v2/auth",
    GOOGLE_TOKEN_URL: "https://oauth2.googleapis.com/token",
    GOOGLE_DRIVE_API: "https://www.googleapis.com/drive/v3",
    ONEDRIVE_AUTH_URL: "https://login.microsoftonline.com/consumers/oauth2/v2.0/authorize",
    ONEDRIVE_TOKEN_URL: "https://login.microsoftonline.com/consumers/oauth2/v2.0/token",
    ONEDRIVE_GRAPH_API: "https://graph.microsoft.com/v1.0"
  };

  // ../../../root/.cache/netcatty-ios/upstream-v1.2.3/domain/syncReliability.ts
  var EMPTY_COUNTS = () => ({
    added: { local: 0, remote: 0 },
    modified: { local: 0, remote: 0 },
    deleted: { local: 0, remote: 0 }
  });
  var OPTIONAL_ENTITY_KEYS = /* @__PURE__ */ new Set([
    "identities",
    "proxyProfiles",
    "snippetPackages",
    "portForwardingRules",
    "browserBookmarks",
    "groupConfigs",
    "monitorPanels",
    "aiSessions"
  ]);
  function fingerprint(value) {
    return JSON.stringify(value, (_key, v) => {
      if (v && typeof v === "object" && !Array.isArray(v)) {
        return Object.keys(v).sort().reduce((acc, k) => {
          acc[k] = v[k];
          return acc;
        }, {});
      }
      return v;
    });
  }
  function entityId(value) {
    return typeof value === "string" ? value : value.id ?? value.path ?? "";
  }
  function entityMap(values) {
    if (!Array.isArray(values)) return /* @__PURE__ */ new Map();
    return new Map(
      values.filter(
        (value) => typeof value === "string" || Boolean(value) && typeof value === "object" && (typeof value.id === "string" || typeof value.path === "string")
      ).map((value) => [entityId(value), value])
    );
  }
  function payloadValues(payload, entityType, base) {
    if (base && OPTIONAL_ENTITY_KEYS.has(entityType) && payload[entityType] === void 0) {
      return base[entityType];
    }
    return payload[entityType];
  }
  function incrementEntity(summary, entityType, updater) {
    const counts = summary.byEntity[entityType] ?? EMPTY_COUNTS();
    updater(counts);
    summary.byEntity[entityType] = counts;
  }
  function recordEntityChanges(summary, entityType, baseValues, localValues, remoteValues) {
    const base = entityMap(baseValues);
    const local = entityMap(localValues);
    const remote = remoteValues === void 0 ? null : entityMap(remoteValues);
    const ids = /* @__PURE__ */ new Set([
      ...base.keys(),
      ...local.keys(),
      ...remote ? remote.keys() : []
    ]);
    for (const id of ids) {
      const baseItem = base.get(id);
      const localItem = local.get(id);
      const remoteItem = remote?.get(id);
      const localAdded = !baseItem && Boolean(localItem);
      const localDeleted = Boolean(baseItem) && !localItem;
      const localModified = Boolean(baseItem && localItem) && fingerprint(baseItem) !== fingerprint(localItem);
      if (localAdded) {
        summary.hasLocalChanges = true;
        incrementEntity(summary, entityType, (counts) => {
          counts.added.local += 1;
        });
      }
      if (localDeleted) {
        summary.hasLocalChanges = true;
        incrementEntity(summary, entityType, (counts) => {
          counts.deleted.local += 1;
        });
      }
      if (localModified) {
        summary.hasLocalChanges = true;
        incrementEntity(summary, entityType, (counts) => {
          counts.modified.local += 1;
        });
      }
      if (!remote) continue;
      const remoteAdded = !baseItem && Boolean(remoteItem);
      const remoteDeleted = Boolean(baseItem) && !remoteItem;
      const remoteModified = Boolean(baseItem && remoteItem) && fingerprint(baseItem) !== fingerprint(remoteItem);
      if (remoteAdded) {
        summary.hasRemoteChanges = true;
        incrementEntity(summary, entityType, (counts) => {
          counts.added.remote += 1;
        });
      }
      if (remoteDeleted) {
        summary.hasRemoteChanges = true;
        incrementEntity(summary, entityType, (counts) => {
          counts.deleted.remote += 1;
        });
      }
      if (remoteModified) {
        summary.hasRemoteChanges = true;
        incrementEntity(summary, entityType, (counts) => {
          counts.modified.remote += 1;
        });
      }
      if (localAdded && remoteAdded && fingerprint(localItem) !== fingerprint(remoteItem)) {
        summary.hasConflicts = true;
        summary.conflicts.push({ entityType, id, kind: "both-added" });
      } else if (localModified && remoteModified && fingerprint(localItem) !== fingerprint(remoteItem)) {
        summary.hasConflicts = true;
        summary.conflicts.push({ entityType, id, kind: "both-modified" });
      } else if (localDeleted && remoteModified) {
        summary.hasConflicts = true;
        summary.conflicts.push({ entityType, id, kind: "local-deleted-remote-modified" });
      } else if (remoteDeleted && localModified) {
        summary.hasConflicts = true;
        summary.conflicts.push({ entityType, id, kind: "remote-deleted-local-modified" });
      }
    }
  }
  function recordSettingsChanges(summary, base, local, remote) {
    const localChanged = fingerprint(local.settings) !== fingerprint(base.settings);
    const remoteChanged = remote !== void 0 && fingerprint(remote.settings) !== fingerprint(base.settings);
    if (localChanged) {
      summary.hasLocalChanges = true;
      incrementEntity(summary, "settings", (counts) => {
        counts.modified.local += 1;
      });
    }
    if (remoteChanged) {
      summary.hasRemoteChanges = true;
      incrementEntity(summary, "settings", (counts) => {
        counts.modified.remote += 1;
      });
    }
    if (localChanged && remoteChanged && fingerprint(local.settings) !== fingerprint(remote?.settings)) {
      summary.hasConflicts = true;
      summary.conflicts.push({ entityType: "settings", kind: "both-modified" });
    }
  }
  function summarizeSyncChanges(base, local, remote) {
    const emptyBase = {
      hosts: [],
      keys: [],
      identities: [],
      proxyProfiles: [],
      snippets: [],
      customGroups: [],
      snippetPackages: [],
      portForwardingRules: [],
      groupConfigs: [],
      settings: void 0,
      syncedAt: 0
    };
    const reference = withHostsSanitizedForSync(base ?? emptyBase);
    const localPayload = withHostsSanitizedForSync(local);
    const remotePayload = remote ? withHostsSanitizedForSync(remote) : void 0;
    const summary = {
      hasLocalChanges: false,
      hasRemoteChanges: false,
      hasConflicts: false,
      byEntity: {},
      conflicts: []
    };
    for (const entityType of CLOUD_SYNC_PAYLOAD_ENTITY_KEYS) {
      recordEntityChanges(
        summary,
        entityType,
        reference[entityType],
        payloadValues(localPayload, entityType, reference),
        remotePayload ? payloadValues(remotePayload, entityType, reference) : void 0
      );
    }
    recordSettingsChanges(summary, reference, localPayload, remotePayload);
    return summary;
  }
  function collectSyncDeletions(base, current, opts) {
    if (!base) return [];
    const deletions = [];
    for (const entityType of CLOUD_SYNC_PAYLOAD_ENTITY_KEYS) {
      const baseItems = entityMap(base[entityType]);
      const currentItems = entityMap(payloadValues(current, entityType, base));
      for (const id of baseItems.keys()) {
        if (!currentItems.has(id)) {
          deletions.push({
            entityType,
            id,
            deletedAt: opts.deletedAt,
            ...opts.deviceId ? { deviceId: opts.deviceId } : {}
          });
        }
      }
    }
    return deletions;
  }
  function mergeDeletionRecords(payload, newDeletions) {
    const byKey = /* @__PURE__ */ new Map();
    for (const record of [...payload.syncMeta?.deletions ?? [], ...newDeletions]) {
      const currentItems = entityMap(payload[record.entityType]);
      if (currentItems.has(record.id)) continue;
      const key = `${record.entityType}:${record.id}`;
      const previous = byKey.get(key);
      if (!previous || record.deletedAt >= previous.deletedAt) {
        byKey.set(key, record);
      }
    }
    return Array.from(byKey.values()).sort(
      (a, b) => a.entityType.localeCompare(b.entityType) || a.id.localeCompare(b.id)
    );
  }
  function withSyncReliabilityMeta(payload, base, opts = {}) {
    const generatedAt = opts.now ?? Date.now();
    const changeSummary = summarizeSyncChanges(base, payload);
    const deletions = mergeDeletionRecords(
      payload,
      [
        ...base?.syncMeta?.deletions ?? [],
        ...collectSyncDeletions(base, payload, {
          deletedAt: generatedAt,
          ...opts.deviceId ? { deviceId: opts.deviceId } : {}
        })
      ]
    );
    const meta = {
      schemaVersion: 1,
      generatedAt,
      ...opts.deviceId ? { deviceId: opts.deviceId } : {},
      ...base?.syncedAt ? { baseSyncedAt: base.syncedAt } : {},
      localChanged: changeSummary.hasLocalChanges,
      deletions,
      changeSummary
    };
    return {
      ...payload,
      syncMeta: meta
    };
  }
  function carryForwardSyncDeletions(payload, sources, opts = {}) {
    const sourceDeletions = sources.flatMap((source) => source.syncMeta?.deletions ?? []);
    const deletions = mergeDeletionRecords(
      {
        ...payload,
        syncMeta: {
          schemaVersion: 1,
          generatedAt: opts.generatedAt ?? Date.now(),
          ...opts.deviceId ? { deviceId: opts.deviceId } : {},
          localChanged: false,
          deletions: sourceDeletions,
          changeSummary: summarizeSyncChanges(null, payload)
        }
      },
      []
    );
    if (deletions.length === 0) return payload;
    return {
      ...payload,
      syncMeta: {
        schemaVersion: 1,
        generatedAt: opts.generatedAt ?? Date.now(),
        ...opts.deviceId ? { deviceId: opts.deviceId } : {},
        localChanged: false,
        deletions,
        changeSummary: summarizeSyncChanges(null, payload)
      }
    };
  }
  function getDeletedEntityIds(payload, entityType) {
    return new Set(
      (payload.syncMeta?.deletions ?? []).filter((record) => record.entityType === entityType).map((record) => record.id)
    );
  }

  // ../../../root/.cache/netcatty-ios/upstream-v1.2.3/domain/pluginSyncSidecar.ts
  var SIDECAR_KINDS = /* @__PURE__ */ new Set([
    "settings",
    "account_baseline",
    "crdt_baseline"
  ]);
  function isPluginSyncSidecarKind(value) {
    return typeof value === "string" && SIDECAR_KINDS.has(value);
  }
  function mergePluginSyncSidecarsThreeWay(params) {
    const strategy = params.strategy ?? "smart";
    const keyOf = (entry) => `${entry.pluginId}\0${entry.kind}\0${entry.key}`;
    const toMap = (entries) => {
      const map = /* @__PURE__ */ new Map();
      for (const entry of entries) {
        if (!entry || typeof entry.pluginId !== "string" || !isPluginSyncSidecarKind(entry.kind)) continue;
        map.set(keyOf(entry), {
          pluginId: entry.pluginId,
          kind: entry.kind,
          key: String(entry.key),
          value: entry.value,
          updatedAt: Number(entry.updatedAt) || 0
        });
      }
      return map;
    };
    const baseMap = toMap(params.base);
    const localMap = toMap(params.local);
    const remoteMap = toMap(params.remote);
    const allKeys = /* @__PURE__ */ new Set([...baseMap.keys(), ...localMap.keys(), ...remoteMap.keys()]);
    const out = [];
    for (const mapKey of allKeys) {
      const b = baseMap.get(mapKey);
      const l = localMap.get(mapKey);
      const r = remoteMap.get(mapKey);
      const kind = l?.kind ?? r?.kind ?? b?.kind;
      if (!kind) continue;
      if (kind !== "settings") {
        if (l && r) {
          if (strategy === "preferCloud") out.push(r);
          else if (strategy === "preferLocal") out.push(l);
          else out.push(l.updatedAt >= r.updatedAt ? l : r);
        } else if (l) out.push(l);
        else if (r) out.push(r);
        continue;
      }
      if (b && !l && r) {
        if (strategy === "preferLocal") continue;
        if (strategy === "preferCloud" || r.updatedAt > b.updatedAt) out.push(r);
        continue;
      }
      if (b && l && !r) {
        if (strategy === "preferCloud") continue;
        if (strategy === "preferLocal" || l.updatedAt > b.updatedAt) out.push(l);
        continue;
      }
      if (b && !l && !r) continue;
      if (!b && l && !r) {
        out.push(l);
        continue;
      }
      if (!b && !l && r) {
        out.push(r);
        continue;
      }
      if (l && r) {
        if (strategy === "preferCloud") {
          out.push(r);
        } else if (strategy === "preferLocal") {
          out.push(l);
        } else if (l.updatedAt !== r.updatedAt) {
          out.push(l.updatedAt > r.updatedAt ? l : r);
        } else {
          const lTie = JSON.stringify(l.value);
          const rTie = JSON.stringify(r.value);
          out.push(lTie >= rTie ? l : r);
        }
        continue;
      }
      if (l) out.push(l);
      else if (r) out.push(r);
    }
    return out.sort((a, b) => {
      if (a.pluginId !== b.pluginId) return a.pluginId < b.pluginId ? -1 : 1;
      if (a.kind !== b.kind) return a.kind < b.kind ? -1 : 1;
      return a.key < b.key ? -1 : a.key > b.key ? 1 : 0;
    });
  }

  // ../../../root/.cache/netcatty-ios/upstream-v1.2.3/domain/aiSessionFork.ts
  function stripSourceOutputHandles(value) {
    return value.replace(/\bhandleId=tool-output-[A-Za-z0-9-]+/g, "[saved output remains in the original chat]").replace(/"handleId"\s*:\s*"tool-output-[A-Za-z0-9-]+"/g, '"handleId":null,"note":"Saved output remains in the original chat"').replace(/\btool-output-[A-Za-z0-9-]+/g, "[saved output remains in the original chat]");
  }
  function stripAttachmentPreview(attachment) {
    return attachment.previewText ? { ...attachment, previewText: stripSourceOutputHandles(attachment.previewText) } : attachment;
  }
  function stripMessageContinuationState(message) {
    const next = {
      ...message,
      content: stripSourceOutputHandles(message.content),
      ...message.attachments ? { attachments: message.attachments.map(stripAttachmentPreview) } : {},
      ...message.images ? { images: message.images.map(stripAttachmentPreview) } : {},
      ...message.thinking ? { thinking: stripSourceOutputHandles(message.thinking) } : {},
      ...message.toolCalls ? {
        toolCalls: message.toolCalls.map((call) => {
          if (call.name !== "tool_output_read" || typeof call.arguments?.handleId !== "string" || !call.arguments.handleId.startsWith("tool-output-")) return call;
          const args = { ...call.arguments };
          delete args.handleId;
          return { ...call, arguments: args };
        })
      } : {},
      ...message.toolResults ? {
        toolResults: message.toolResults.map((result) => ({
          ...result,
          ...result.content ? { content: stripSourceOutputHandles(result.content) } : {}
        }))
      } : {}
    };
    delete next.statusText;
    delete next.pendingApproval;
    return next;
  }

  // ../../../root/.cache/netcatty-ios/upstream-v1.2.3/domain/syncMerge.ts
  var OPTIONAL_ENTITY_KEYS2 = /* @__PURE__ */ new Set([
    "identities",
    "proxyProfiles",
    "snippetPackages",
    "notes",
    "noteGroups",
    "portForwardingRules",
    "browserBookmarks",
    "groupConfigs",
    "monitorPanels",
    "aiSessions"
  ]);
  function fingerprint2(value) {
    return JSON.stringify(value, (_key, v) => {
      if (v && typeof v === "object" && !Array.isArray(v)) {
        return Object.keys(v).sort().reduce((acc, k) => {
          acc[k] = v[k];
          return acc;
        }, {});
      }
      return v;
    });
  }
  function entityArray(payload, key, fallback) {
    if (OPTIONAL_ENTITY_KEYS2.has(key) && payload[key] === void 0) {
      return fallback;
    }
    const value = payload[key];
    return Array.isArray(value) ? value : [];
  }
  function mergeEntityArrays(base, local, remote, tombstones, options) {
    const baseMap = new Map(base.map((e) => [e.id, e]));
    const localMap = new Map(local.map((e) => [e.id, e]));
    const remoteMap = new Map(remote.map((e) => [e.id, e]));
    const allIds = /* @__PURE__ */ new Set([
      ...baseMap.keys(),
      ...localMap.keys(),
      ...remoteMap.keys()
    ]);
    const merged = [];
    let conflicts = 0;
    const added = { local: 0, remote: 0 };
    const deleted = { local: 0, remote: 0 };
    const modified = { local: 0, remote: 0 };
    for (const id of allIds) {
      const baseItem = baseMap.get(id);
      const localItem = localMap.get(id);
      const remoteItem = remoteMap.get(id);
      const inBase = baseItem !== void 0;
      const inLocal = localItem !== void 0;
      const inRemote = remoteItem !== void 0;
      if (!options?.preserveDeletions && !inBase && inLocal && !inRemote && tombstones?.remote.has(id)) {
        deleted.remote++;
      } else if (!options?.preserveDeletions && !inBase && !inLocal && inRemote && tombstones?.local.has(id)) {
        deleted.local++;
      } else if (!inBase && inLocal && !inRemote) {
        merged.push(localItem);
        added.local++;
      } else if (!inBase && !inLocal && inRemote) {
        merged.push(remoteItem);
        added.remote++;
      } else if (!inBase && inLocal && inRemote) {
        merged.push(localItem);
        if (fingerprint2(localItem) !== fingerprint2(remoteItem)) {
          conflicts++;
        }
      } else if (inBase && inLocal && inRemote) {
        const localChanged = fingerprint2(localItem) !== fingerprint2(baseItem);
        const remoteChanged = fingerprint2(remoteItem) !== fingerprint2(baseItem);
        if (!localChanged && !remoteChanged) {
          merged.push(baseItem);
        } else if (localChanged && !remoteChanged) {
          merged.push(localItem);
          modified.local++;
        } else if (!localChanged && remoteChanged) {
          merged.push(remoteItem);
          modified.remote++;
        } else {
          if (options?.mergeFields) {
            const combined = { ...remoteItem };
            let conflicted = false;
            for (const field of Object.keys(localItem)) {
              const localChanged2 = fingerprint2(localItem[field]) !== fingerprint2(baseItem[field]);
              const remoteChanged2 = fingerprint2(remoteItem[field]) !== fingerprint2(baseItem[field]);
              if (localChanged2) combined[field] = localItem[field];
              if (localChanged2 && remoteChanged2 && fingerprint2(localItem[field]) !== fingerprint2(remoteItem[field])) conflicted = true;
            }
            merged.push(combined);
            if (conflicted) conflicts++;
          } else {
            merged.push(localItem);
            if (fingerprint2(localItem) !== fingerprint2(remoteItem)) conflicts++;
          }
          modified.local++;
          modified.remote++;
        }
      } else if (inBase && !inLocal && inRemote) {
        const remoteChanged = fingerprint2(remoteItem) !== fingerprint2(baseItem);
        if (remoteChanged && !options?.deleteWins) {
          merged.push(remoteItem);
          conflicts++;
        } else if (options?.preserveDeletions) {
          merged.push(remoteItem);
          deleted.local++;
        } else {
          deleted.local++;
        }
      } else if (inBase && inLocal && !inRemote) {
        const localChanged = fingerprint2(localItem) !== fingerprint2(baseItem);
        if (localChanged && !options?.deleteWins) {
          merged.push(localItem);
          conflicts++;
        } else if (options?.preserveDeletions) {
          merged.push(localItem);
          deleted.remote++;
        } else {
          deleted.remote++;
        }
      }
    }
    return { merged, conflicts, added, deleted, modified };
  }
  function stripAiSessionDeviceState(session) {
    const messages = Array.isArray(session.messages) ? session.messages.map((message) => {
      if (!message || typeof message !== "object") return message;
      const source = message;
      const portable = typeof source.id === "string" && typeof source.content === "string" && ["user", "assistant", "system", "tool"].includes(source.role) ? stripMessageContinuationState(source) : source;
      const next = { ...portable };
      delete next.statusText;
      delete next.pendingApproval;
      if (next.executionStatus === "pending" || next.executionStatus === "running") {
        next.executionStatus = "cancelled";
      }
      return next;
    }) : [];
    const portableSession = { ...session, messages };
    delete portableSession.externalSessionId;
    delete portableSession.workspaceNameSnapshot;
    return portableSession;
  }
  function stripAiSessionPayloadForSync(sessions) {
    if (!Array.isArray(sessions)) return [];
    return sessions.map((session) => {
      const portable = stripAiSessionDeviceState(session);
      const messages = (portable.messages ?? []).map((message) => {
        if (!message || typeof message !== "object") return message;
        const { attachments, images, ...rest } = message;
        if (attachments === void 0 && images === void 0) return rest;
        return {
          ...rest,
          ...attachments ? { attachments: stripAttachmentBlobs(attachments) } : {},
          ...images ? { images: stripAttachmentBlobs(images) } : {}
        };
      });
      return { ...portable, messages };
    });
  }
  function stripAttachmentBlobs(attachments) {
    if (!Array.isArray(attachments)) return attachments;
    return attachments.map((attachment) => {
      if (!attachment || typeof attachment !== "object") return attachment;
      const source = attachment;
      const metadata = Object.fromEntries(
        ["mediaType", "filename", "terminalSelection", "vaultNoteId", "vaultNoteTitle", "lineCount"].filter((key) => source[key] !== void 0).map((key) => [key, source[key]])
      );
      return { ...metadata, base64Data: "", contentUnavailable: true };
    });
  }
  function mergeAiSessionArrays(base, local, remote, tombstones, options) {
    const baseMap = new Map(base.map((e) => [e.id, e]));
    const localMap = new Map(local.map((e) => [e.id, e]));
    const remoteMap = new Map(remote.map((e) => [e.id, e]));
    const allIds = /* @__PURE__ */ new Set([...baseMap.keys(), ...localMap.keys(), ...remoteMap.keys()]);
    const merged = [];
    let conflicts = 0;
    const added = { local: 0, remote: 0 };
    const deleted = { local: 0, remote: 0 };
    const modified = { local: 0, remote: 0 };
    for (const id of allIds) {
      const baseItem = baseMap.get(id);
      const localItem = localMap.get(id);
      const remoteItem = remoteMap.get(id);
      const inBase = baseItem !== void 0;
      const inLocal = localItem !== void 0;
      const inRemote = remoteItem !== void 0;
      if (!options?.preserveDeletions && !inBase && inLocal && !inRemote && tombstones?.remote.has(id)) {
        deleted.remote++;
        continue;
      }
      if (!options?.preserveDeletions && !inBase && !inLocal && inRemote && tombstones?.local.has(id)) {
        deleted.local++;
        continue;
      }
      if (!inBase && inLocal && !inRemote) {
        merged.push(localItem);
        added.local++;
        continue;
      }
      if (!inBase && !inLocal && inRemote) {
        merged.push(remoteItem);
        added.remote++;
        continue;
      }
      if (!inBase && inLocal && inRemote) {
        merged.push(mergeAiSessionPair(localItem, remoteItem));
        conflicts++;
        continue;
      }
      if (inBase && inLocal && inRemote) {
        merged.push(mergeAiSessionPair(localItem, remoteItem));
        if (fingerprint2(localItem) !== fingerprint2(remoteItem)) {
          modified.local++;
          modified.remote++;
          conflicts++;
        }
        continue;
      }
      if (inBase && inLocal && !inRemote) {
        const localChanged = fingerprint2(localItem) !== fingerprint2(baseItem);
        if (localChanged || options?.preserveDeletions) {
          merged.push(localItem);
          if (localChanged) conflicts++;
          deleted.remote++;
        } else {
          deleted.remote++;
        }
        continue;
      }
      if (inBase && !inLocal && inRemote) {
        const remoteChanged = fingerprint2(remoteItem) !== fingerprint2(baseItem);
        if (remoteChanged || options?.preserveDeletions) {
          merged.push(remoteItem);
          if (remoteChanged) conflicts++;
          deleted.local++;
        } else {
          deleted.local++;
        }
        continue;
      }
    }
    return { merged, conflicts, added, deleted, modified };
  }
  function retainAvailableAttachments(preferred, other) {
    const result = { ...preferred };
    const previous = other;
    for (const field of ["attachments", "images"]) {
      const attachments = result[field];
      const available = previous[field] ?? previous[field === "attachments" ? "images" : "attachments"];
      if (!Array.isArray(attachments) || !Array.isArray(available)) continue;
      const used = /* @__PURE__ */ new Set();
      result[field] = attachments.map((attachment, index) => {
        if (!attachment || typeof attachment !== "object") return attachment;
        const metadata = attachment;
        const matches = (candidate, candidateIndex) => {
          if (used.has(candidateIndex)) return false;
          if (!candidate || typeof candidate !== "object") return false;
          const value = candidate;
          return typeof value.base64Data === "string" && value.base64Data.length > 0 && ["filename", "mediaType", "terminalSelection", "vaultNoteId"].every((key) => value[key] === metadata[key]);
        };
        const matchIndex = matches(available[index], index) ? index : available.findIndex(matches);
        if (matchIndex >= 0) used.add(matchIndex);
        if (typeof metadata.base64Data === "string" && metadata.base64Data.length > 0) return attachment;
        if (matchIndex < 0) return attachment;
        const match = available[matchIndex];
        const restored = { ...metadata, base64Data: match.base64Data };
        for (const key of ["previewText", "dataUrl", "filePath"]) {
          if (match[key] !== void 0) restored[key] = match[key];
        }
        delete restored.contentUnavailable;
        return restored;
      });
    }
    return result;
  }
  function aiMessageKey(message) {
    return message.id ?? `${message.timestamp ?? 0}:${fingerprint2(message)}`;
  }
  function mergeAiMessageOrder(a, b) {
    const keysA = a.map(aiMessageKey);
    const keysB = b.map(aiMessageKey);
    const indexB = new Map(keysB.map((key, index) => [key, index]));
    const ordered = /* @__PURE__ */ new Set();
    const appendSegments = (left, right) => {
      const leftKey = left[0] && aiMessageKey(left[0]);
      const rightKey = right[0] && aiMessageKey(right[0]);
      const leftFirst = !rightKey || leftKey && ((left[0].timestamp ?? 0) < (right[0].timestamp ?? 0) || (left[0].timestamp ?? 0) === (right[0].timestamp ?? 0) && leftKey < rightKey);
      for (const segment of leftFirst ? [left, right] : [right, left]) {
        for (const message of segment) ordered.add(aiMessageKey(message));
      }
    };
    let startA = 0;
    let startB = 0;
    for (let indexA = 0; indexA < keysA.length; indexA++) {
      const otherIndex = indexB.get(keysA[indexA]);
      if (otherIndex === void 0 || otherIndex < startB) continue;
      appendSegments(a.slice(startA, indexA), b.slice(startB, otherIndex));
      ordered.add(keysA[indexA]);
      startA = indexA + 1;
      startB = otherIndex + 1;
    }
    appendSegments(a.slice(startA), b.slice(startB));
    return [...ordered];
  }
  function hasSameWorkspaceBinding(a, b) {
    return a.scope?.type === "workspace" && Boolean(a.scope.targetId) && b.scope?.type === "workspace" && a.scope.targetId === b.scope.targetId;
  }
  function mergeAiSessionPair(a, b) {
    const newer = (b.updatedAt ?? 0) > (a.updatedAt ?? 0) ? b : a;
    const older = newer === a ? b : a;
    const seen = /* @__PURE__ */ new Map();
    for (const session of [older, newer]) {
      for (const message of session.messages ?? []) {
        const key = aiMessageKey(message);
        const existing = seen.get(key);
        seen.set(key, existing ? retainAvailableAttachments(message, existing) : message);
      }
    }
    const [primary, secondary] = (a.updatedAt ?? 0) !== (b.updatedAt ?? 0) ? [newer, older] : JSON.stringify((a.messages ?? []).map(aiMessageKey)) <= JSON.stringify((b.messages ?? []).map(aiMessageKey)) ? [a, b] : [b, a];
    const messages = mergeAiMessageOrder(primary.messages ?? [], secondary.messages ?? []).map((key) => seen.get(key));
    const merged = { ...newer, messages, updatedAt: Math.max(a.updatedAt ?? 0, b.updatedAt ?? 0) };
    const newerFields = newer;
    const olderFields = older;
    if (!merged.workspaceNameSnapshot && olderFields.workspaceNameSnapshot && hasSameWorkspaceBinding(newerFields, olderFields)) {
      merged.workspaceNameSnapshot = olderFields.workspaceNameSnapshot;
    }
    const count = merged.contextCompaction?.compactedMessageCount;
    if (count && count > 0) {
      const portablePrefix = (items) => stripAiSessionPayloadForSync([{ messages: items.slice(0, count) }])[0].messages;
      if (fingerprint2(portablePrefix(newer.messages ?? [])) !== fingerprint2(portablePrefix(messages))) {
        delete merged.contextCompaction;
      }
    }
    return merged;
  }
  function mergeStringArrays(base, local, remote, tombstones, options) {
    const baseSet = new Set(base);
    const localSet = new Set(local);
    const remoteSet = new Set(remote);
    const result = /* @__PURE__ */ new Set();
    const allValues = /* @__PURE__ */ new Set([...baseSet, ...localSet, ...remoteSet]);
    for (const value of allValues) {
      const inBase = baseSet.has(value);
      const inLocal = localSet.has(value);
      const inRemote = remoteSet.has(value);
      if (!options?.preserveDeletions && !inBase && inLocal && !inRemote && tombstones?.remote.has(value)) {
      } else if (!options?.preserveDeletions && !inBase && !inLocal && inRemote && tombstones?.local.has(value)) {
      } else if (!inBase) {
        if (inLocal || inRemote) result.add(value);
      } else {
        const localDeleted = !inLocal;
        const remoteDeleted = !inRemote;
        if (localDeleted && remoteDeleted) {
        } else if (localDeleted || remoteDeleted) {
          if (!options?.preserveDeletions) {
          } else {
            result.add(value);
          }
        } else {
          result.add(value);
        }
      }
    }
    return [...result];
  }
  function isIdArray(arr) {
    return arr.length > 0 && typeof arr[0] === "object" && arr[0] !== null && "id" in arr[0];
  }
  function isEmptyPlainObject(value) {
    return value !== null && typeof value === "object" && !Array.isArray(value) && Object.keys(value).length === 0;
  }
  function mergeSettingsDeep(base, local, remote, preferRemoteOnConflict) {
    const allKeys = /* @__PURE__ */ new Set([
      ...Object.keys(base),
      ...Object.keys(local),
      ...Object.keys(remote)
    ]);
    const merged = {};
    for (const key of allKeys) {
      const bVal = base[key];
      const lVal = local[key];
      const rVal = remote[key];
      const lChanged = fingerprint2(lVal) !== fingerprint2(bVal);
      const rChanged = fingerprint2(rVal) !== fingerprint2(bVal);
      if (!lChanged && !rChanged) {
        if (bVal !== void 0) merged[key] = bVal;
      } else if (lChanged && !rChanged) {
        if (lVal !== void 0) merged[key] = lVal;
      } else if (!lChanged && rChanged) {
        if (rVal !== void 0) merged[key] = rVal;
      } else {
        if (lVal && rVal && typeof lVal === "object" && !Array.isArray(lVal) && typeof rVal === "object" && !Array.isArray(rVal)) {
          merged[key] = preferRemoteOnConflict && isEmptyPlainObject(rVal) ? rVal : mergeSettingsDeep(
            bVal && typeof bVal === "object" && !Array.isArray(bVal) ? bVal : {},
            lVal,
            rVal,
            preferRemoteOnConflict
          );
        } else if (preferRemoteOnConflict && Array.isArray(lVal) && Array.isArray(rVal) && (isIdArray(lVal) || isIdArray(rVal) || isIdArray(Array.isArray(bVal) ? bVal : []))) {
          const bArr = Array.isArray(bVal) ? bVal : [];
          const result = mergeEntityArrays(
            bArr,
            rVal,
            lVal
          );
          merged[key] = result.merged;
        } else if (preferRemoteOnConflict && rVal !== void 0) {
          merged[key] = rVal;
        } else if (lVal !== void 0) {
          merged[key] = lVal;
        }
      }
    }
    return merged;
  }
  function mergeSettings(base, local, remote, preferRemoteOnConflict) {
    if (!local && !remote) return void 0;
    if (!local) return remote;
    if (!remote) return local;
    const b = base ?? {};
    const allKeys = /* @__PURE__ */ new Set([
      ...Object.keys(b),
      ...Object.keys(local),
      ...Object.keys(remote)
    ]);
    const merged = {};
    for (const key of allKeys) {
      const bVal = b[key];
      const lVal = local[key];
      const rVal = remote[key];
      const lChanged = fingerprint2(lVal) !== fingerprint2(bVal);
      const rChanged = fingerprint2(rVal) !== fingerprint2(bVal);
      if (!lChanged && !rChanged) {
        if (bVal !== void 0) merged[key] = bVal;
      } else if (lChanged && !rChanged) {
        if (lVal !== void 0) merged[key] = lVal;
      } else if (!lChanged && rChanged) {
        if (rVal !== void 0) merged[key] = rVal;
      } else {
        if (lVal && rVal && typeof lVal === "object" && !Array.isArray(lVal) && typeof rVal === "object" && !Array.isArray(rVal)) {
          merged[key] = preferRemoteOnConflict && isEmptyPlainObject(rVal) ? rVal : mergeSettingsDeep(
            bVal && typeof bVal === "object" && !Array.isArray(bVal) ? bVal : {},
            lVal,
            rVal,
            preferRemoteOnConflict
          );
        } else if (Array.isArray(lVal) && Array.isArray(rVal) && (isIdArray(lVal) || isIdArray(rVal) || isIdArray(Array.isArray(bVal) ? bVal : []))) {
          const bArr = Array.isArray(bVal) ? bVal : [];
          const preferred = preferRemoteOnConflict ? rVal : lVal;
          const other = preferRemoteOnConflict ? lVal : rVal;
          const result = mergeEntityArrays(
            bArr,
            preferred,
            other
          );
          merged[key] = result.merged;
        } else if (preferRemoteOnConflict && rVal !== void 0) {
          merged[key] = rVal;
        } else if (lVal !== void 0) {
          merged[key] = lVal;
        }
      }
    }
    const terminalSettings = merged.terminalSettings;
    if (terminalSettings && typeof terminalSettings === "object" && !Array.isArray(terminalSettings) && terminalSettings.autoCloseOnExit === true && !payloadOptsIntoAutoClose(local) && !payloadOptsIntoAutoClose(remote)) {
      merged.terminalSettings = {
        ...terminalSettings,
        autoCloseOnExit: false
      };
    }
    return Object.keys(merged).length > 0 ? merged : void 0;
  }
  function mergeSyncPayloads(base, local, remote, options) {
    const preserveDeletions = options?.preserveDeletions === true;
    const mergeOptions = { preserveDeletions };
    const emptyBase = {
      hosts: [],
      keys: [],
      identities: [],
      proxyProfiles: [],
      snippets: [],
      customGroups: [],
      snippetPackages: [],
      notes: [],
      noteGroups: [],
      portForwardingRules: [],
      aiSessions: [],
      browserBookmarks: [],
      settings: void 0,
      syncedAt: 0
    };
    const b = base ?? emptyBase;
    const summary = {
      added: { local: 0, remote: 0 },
      deleted: { local: 0, remote: 0 },
      modified: { local: 0, remote: 0, conflicts: 0 }
    };
    const tombstones = (entityType) => ({
      local: getDeletedEntityIds(local, entityType),
      remote: getDeletedEntityIds(remote, entityType)
    });
    const hosts = mergeEntityArrays(
      sanitizeHostsForSync(b.hosts) ?? [],
      sanitizeHostsForSync(local.hosts) ?? [],
      sanitizeHostsForSync(remote.hosts) ?? [],
      tombstones("hosts"),
      mergeOptions
    );
    const keys = mergeEntityArrays(b.keys ?? [], local.keys ?? [], remote.keys ?? [], tombstones("keys"), mergeOptions);
    const baseIdentities = b.identities ?? [];
    const identities = mergeEntityArrays(
      baseIdentities,
      entityArray(local, "identities", baseIdentities),
      entityArray(remote, "identities", baseIdentities),
      tombstones("identities"),
      mergeOptions
    );
    const baseProxyProfiles = b.proxyProfiles ?? [];
    const proxyProfiles = mergeEntityArrays(
      baseProxyProfiles,
      entityArray(local, "proxyProfiles", baseProxyProfiles),
      entityArray(remote, "proxyProfiles", baseProxyProfiles),
      tombstones("proxyProfiles"),
      mergeOptions
    );
    const snippets = mergeEntityArrays(b.snippets ?? [], local.snippets ?? [], remote.snippets ?? [], tombstones("snippets"), mergeOptions);
    const baseMonitorPanels = b.monitorPanels ?? [];
    const monitorPanels = mergeEntityArrays(baseMonitorPanels, entityArray(local, "monitorPanels", baseMonitorPanels), entityArray(remote, "monitorPanels", baseMonitorPanels), tombstones("monitorPanels"), { ...mergeOptions, mergeFields: true, deleteWins: true });
    const baseNotes = b.notes ?? [];
    const notes = mergeEntityArrays(
      baseNotes,
      entityArray(local, "notes", baseNotes),
      entityArray(remote, "notes", baseNotes),
      tombstones("notes"),
      mergeOptions
    );
    const basePortForwardingRules = b.portForwardingRules ?? [];
    const portForwardingRules = mergeEntityArrays(
      basePortForwardingRules,
      entityArray(local, "portForwardingRules", basePortForwardingRules),
      entityArray(remote, "portForwardingRules", basePortForwardingRules),
      tombstones("portForwardingRules"),
      mergeOptions
    );
    const baseBrowserBookmarks = b.browserBookmarks ?? [];
    const browserBookmarks = mergeEntityArrays(
      baseBrowserBookmarks,
      entityArray(local, "browserBookmarks", baseBrowserBookmarks),
      entityArray(remote, "browserBookmarks", baseBrowserBookmarks),
      tombstones("browserBookmarks"),
      mergeOptions
    );
    const wrapGC = (arr) => (arr ?? []).map((gc) => ({ ...gc, id: gc.path }));
    const unwrapGC = (arr) => arr.map(({ id: _id, ...rest }) => rest);
    const baseGroupConfigs = b.groupConfigs ?? [];
    const groupConfigsResult = mergeEntityArrays(
      wrapGC(baseGroupConfigs),
      wrapGC(entityArray(local, "groupConfigs", baseGroupConfigs)),
      wrapGC(entityArray(remote, "groupConfigs", baseGroupConfigs)),
      tombstones("groupConfigs"),
      mergeOptions
    );
    const baseAiSessions = b.aiSessions ?? [];
    const aiSessions = mergeAiSessionArrays(
      baseAiSessions,
      entityArray(local, "aiSessions", baseAiSessions),
      entityArray(remote, "aiSessions", baseAiSessions),
      tombstones("aiSessions"),
      mergeOptions
    );
    const entityResults = [hosts, keys, identities, proxyProfiles, snippets, monitorPanels, notes, portForwardingRules, browserBookmarks, groupConfigsResult, aiSessions];
    for (const r of entityResults) {
      summary.added.local += r.added.local;
      summary.added.remote += r.added.remote;
      summary.deleted.local += r.deleted.local;
      summary.deleted.remote += r.deleted.remote;
      summary.modified.local += r.modified.local;
      summary.modified.remote += r.modified.remote;
      summary.modified.conflicts += r.conflicts;
    }
    const customGroups = mergeStringArrays(
      b.customGroups ?? [],
      local.customGroups ?? [],
      remote.customGroups ?? [],
      tombstones("customGroups"),
      mergeOptions
    );
    const baseSnippetPackages = b.snippetPackages ?? [];
    const snippetPackages = mergeStringArrays(
      baseSnippetPackages,
      entityArray(local, "snippetPackages", baseSnippetPackages),
      entityArray(remote, "snippetPackages", baseSnippetPackages),
      tombstones("snippetPackages"),
      mergeOptions
    );
    const baseNoteGroups = b.noteGroups ?? [];
    const noteGroups = mergeStringArrays(
      baseNoteGroups,
      entityArray(local, "noteGroups", baseNoteGroups),
      entityArray(remote, "noteGroups", baseNoteGroups),
      tombstones("noteGroups"),
      mergeOptions
    );
    const settings = mergeSettings(
      b.settings,
      local.settings,
      remote.settings,
      base === null
    );
    if (settings?.sftpGlobalBookmarks && settings.sftpGlobalBookmarks.length > 0) {
      const seenPaths = /* @__PURE__ */ new Set();
      settings.sftpGlobalBookmarks = settings.sftpGlobalBookmarks.filter((bm) => {
        if (seenPaths.has(bm.path)) return false;
        seenPaths.add(bm.path);
        return true;
      });
    }
    const groupConfigs = unwrapGC(groupConfigsResult.merged);
    const restoredGroupPaths = new Set([
      ...local.customGroups ?? [],
      ...remote.customGroups ?? []
    ].filter((path) => !customGroups.includes(path) && hosts.merged.some((host) => host.group === path || host.group?.startsWith(`${path}/`))));
    customGroups.push(...restoredGroupPaths);
    const configPaths = new Set(groupConfigs.map((config) => config.path));
    for (const config of [...local.groupConfigs ?? [], ...remote.groupConfigs ?? []]) {
      if (restoredGroupPaths.has(config.path) && !configPaths.has(config.path)) {
        groupConfigs.push(config);
        configPaths.add(config.path);
      }
    }
    const baseHasSidecars = Object.prototype.hasOwnProperty.call(b, "pluginSidecars");
    const localHasSidecars = Object.prototype.hasOwnProperty.call(local, "pluginSidecars");
    const remoteHasSidecars = Object.prototype.hasOwnProperty.call(remote, "pluginSidecars");
    const baseSidecars = Array.isArray(b.pluginSidecars?.entries) ? b.pluginSidecars.entries : [];
    const localSidecars = localHasSidecars ? Array.isArray(local.pluginSidecars?.entries) ? local.pluginSidecars.entries : [] : baseSidecars;
    const remoteSidecars = remoteHasSidecars ? Array.isArray(remote.pluginSidecars?.entries) ? remote.pluginSidecars.entries : [] : baseSidecars;
    const mergedSidecarEntries = mergePluginSyncSidecarsThreeWay({
      base: baseSidecars,
      local: localSidecars,
      remote: remoteSidecars
    });
    const anySideHadPluginSidecars = baseHasSidecars || localHasSidecars || remoteHasSidecars;
    const payload = carryForwardSyncDeletions({
      hosts: hosts.merged,
      keys: keys.merged,
      identities: identities.merged,
      proxyProfiles: proxyProfiles.merged,
      snippets: snippets.merged,
      monitorPanels: monitorPanels.merged,
      customGroups,
      snippetPackages,
      notes: notes.merged,
      noteGroups,
      portForwardingRules: portForwardingRules.merged,
      browserBookmarks: browserBookmarks.merged,
      groupConfigs,
      ...base?.aiSessions !== void 0 || local.aiSessions !== void 0 || remote.aiSessions !== void 0 ? { aiSessions: aiSessions.merged } : {},
      settings,
      ...mergedSidecarEntries.length > 0 || anySideHadPluginSidecars ? { pluginSidecars: { version: 1, entries: mergedSidecarEntries } } : {},
      syncedAt: Date.now()
    }, [local, remote]);
    return {
      payload,
      hadConflicts: summary.modified.conflicts > 0,
      summary
    };
  }

  // ../../../root/.cache/netcatty-ios/upstream-v1.2.3/domain/credentials.ts
  var CREDENTIAL_ENCRYPTION_PREFIX = "enc:v1:";
  var BASE64_RE = /^[A-Za-z0-9+/]+=*$/;
  var V10_HEADER = [118, 49, 48];
  var V11_HEADER = [118, 49, 49];
  var DPAPI_BLOB_PREFIX = [
    1,
    0,
    0,
    0,
    208,
    140,
    157,
    223,
    1,
    21,
    209,
    17,
    140,
    122,
    0,
    192,
    79,
    194,
    151,
    235
  ];
  var MIN_V10_V11_CIPHERTEXT_BYTES = 19;
  var MIN_V10_V11_GCM_CIPHERTEXT_BYTES = 31;
  var MIN_DPAPI_CIPHERTEXT_BYTES = DPAPI_BLOB_PREFIX.length + 1;
  var decodeBase64Bytes = (payload) => {
    try {
      if (typeof atob === "function") {
        const binary = atob(payload);
        const out = new Uint8Array(binary.length);
        for (let i = 0; i < binary.length; i += 1) {
          out[i] = binary.charCodeAt(i);
        }
        return out;
      }
    } catch {
    }
    if (typeof Buffer !== "undefined") {
      try {
        return new Uint8Array(Buffer.from(payload, "base64"));
      } catch {
        return null;
      }
    }
    return null;
  };
  var startsWithBytes = (decoded, prefix) => {
    if (decoded.byteLength < prefix.length) return false;
    return prefix.every((byte, index) => decoded[index] === byte);
  };
  var isValidV10V11CiphertextLength = (byteLength) => {
    if (byteLength >= MIN_V10_V11_GCM_CIPHERTEXT_BYTES) return true;
    return byteLength >= MIN_V10_V11_CIPHERTEXT_BYTES && (byteLength - 3) % 16 === 0;
  };
  var isEncryptedCredentialPlaceholder = (value) => {
    if (typeof value !== "string" || !value.startsWith(CREDENTIAL_ENCRYPTION_PREFIX)) {
      return false;
    }
    const payload = value.slice(CREDENTIAL_ENCRYPTION_PREFIX.length);
    if (!payload || !BASE64_RE.test(payload)) return false;
    const decoded = decodeBase64Bytes(payload);
    if (!decoded) return false;
    if (startsWithBytes(decoded, V10_HEADER) || startsWithBytes(decoded, V11_HEADER)) {
      return isValidV10V11CiphertextLength(decoded.byteLength);
    }
    if (startsWithBytes(decoded, DPAPI_BLOB_PREFIX)) {
      return decoded.byteLength >= MIN_DPAPI_CIPHERTEXT_BYTES;
    }
    return false;
  };
  var stripSyncPayloadEncryptedCredentials = (payload) => {
    const hosts = payload.hosts.map((host) => {
      const next = { ...host };
      if (isEncryptedCredentialPlaceholder(next.password)) delete next.password;
      if (isEncryptedCredentialPlaceholder(next.telnetPassword)) delete next.telnetPassword;
      if (next.proxyConfig && isEncryptedCredentialPlaceholder(next.proxyConfig.password)) {
        const { password: _removed, ...proxyRest } = next.proxyConfig;
        next.proxyConfig = proxyRest;
      }
      if (next.totp && isEncryptedCredentialPlaceholder(next.totp.uri)) {
        delete next.totp;
      }
      return next;
    });
    const keys = payload.keys.map((key) => {
      const next = { ...key };
      if (isEncryptedCredentialPlaceholder(next.privateKey)) next.privateKey = "";
      if (isEncryptedCredentialPlaceholder(next.passphrase)) delete next.passphrase;
      return next;
    });
    const identities = payload.identities?.map((identity) => {
      if (!isEncryptedCredentialPlaceholder(identity.password)) return identity;
      const next = { ...identity };
      delete next.password;
      return next;
    });
    const proxyProfiles = payload.proxyProfiles?.map((profile) => {
      if (!isEncryptedCredentialPlaceholder(profile.config.password)) return profile;
      const { password: _removed, ...configRest } = profile.config;
      return { ...profile, config: configRest };
    });
    const groupConfigs = payload.groupConfigs?.map((config) => {
      const next = { ...config };
      if (isEncryptedCredentialPlaceholder(next.password)) delete next.password;
      if (isEncryptedCredentialPlaceholder(next.telnetPassword)) delete next.telnetPassword;
      if (next.proxyConfig && isEncryptedCredentialPlaceholder(next.proxyConfig.password)) {
        const { password: _removed, ...proxyRest } = next.proxyConfig;
        next.proxyConfig = proxyRest;
      }
      return next;
    });
    return {
      ...payload,
      hosts,
      keys,
      identities: identities ?? payload.identities,
      proxyProfiles: proxyProfiles ?? payload.proxyProfiles,
      groupConfigs: groupConfigs ?? payload.groupConfigs
    };
  };
  var usableCredential = (value) => {
    if (typeof value !== "string" || value.length === 0) return void 0;
    if (isEncryptedCredentialPlaceholder(value)) return void 0;
    return value;
  };
  var healPoisonedCredential = (preferredEntity, preferredValue, fallbackValue) => {
    if (preferredEntity) {
      if (isEncryptedCredentialPlaceholder(preferredValue)) {
        return usableCredential(fallbackValue);
      }
      return usableCredential(preferredValue);
    }
    return usableCredential(fallbackValue);
  };
  var healPoisonedSecretsForMerge = (poisoned, preferred, fallback) => {
    const preferredHosts = new Map(preferred.hosts.map((host) => [host.id, host]));
    const fallbackHosts = new Map((fallback?.hosts ?? []).map((host) => [host.id, host]));
    const hosts = poisoned.hosts.map((host) => {
      const preferredHost = preferredHosts.get(host.id);
      const fallbackHost = fallbackHosts.get(host.id);
      const next = { ...host };
      if (isEncryptedCredentialPlaceholder(next.password)) {
        const healed = healPoisonedCredential(
          preferredHost,
          preferredHost?.password,
          fallbackHost?.password
        );
        if (healed !== void 0) next.password = healed;
        else delete next.password;
      }
      if (isEncryptedCredentialPlaceholder(next.telnetPassword)) {
        const healed = healPoisonedCredential(
          preferredHost,
          preferredHost?.telnetPassword,
          fallbackHost?.telnetPassword
        );
        if (healed !== void 0) next.telnetPassword = healed;
        else delete next.telnetPassword;
      }
      if (next.proxyConfig && isEncryptedCredentialPlaceholder(next.proxyConfig.password)) {
        const healed = healPoisonedCredential(
          preferredHost,
          preferredHost?.proxyConfig?.password,
          fallbackHost?.proxyConfig?.password
        );
        if (healed !== void 0) {
          next.proxyConfig = { ...next.proxyConfig, password: healed };
        } else {
          const { password: _removed, ...proxyRest } = next.proxyConfig;
          next.proxyConfig = proxyRest;
        }
      }
      if (next.totp && isEncryptedCredentialPlaceholder(next.totp.uri)) {
        const healed = healPoisonedCredential(
          preferredHost,
          preferredHost?.totp?.uri,
          fallbackHost?.totp?.uri
        );
        if (healed !== void 0) next.totp = { ...next.totp, uri: healed };
        else delete next.totp;
      }
      return next;
    });
    const preferredKeys = new Map(preferred.keys.map((key) => [key.id, key]));
    const fallbackKeys = new Map((fallback?.keys ?? []).map((key) => [key.id, key]));
    const keys = poisoned.keys.map((key) => {
      const preferredKey = preferredKeys.get(key.id);
      const fallbackKey = fallbackKeys.get(key.id);
      const next = { ...key };
      if (isEncryptedCredentialPlaceholder(next.privateKey)) {
        next.privateKey = healPoisonedCredential(
          preferredKey,
          preferredKey?.privateKey,
          fallbackKey?.privateKey
        ) ?? "";
      }
      if (isEncryptedCredentialPlaceholder(next.passphrase)) {
        const healed = healPoisonedCredential(
          preferredKey,
          preferredKey?.passphrase,
          fallbackKey?.passphrase
        );
        if (healed !== void 0) next.passphrase = healed;
        else delete next.passphrase;
      }
      return next;
    });
    const preferredIdentities = new Map((preferred.identities ?? []).map((identity) => [identity.id, identity]));
    const fallbackIdentities = new Map((fallback?.identities ?? []).map((identity) => [identity.id, identity]));
    const identities = poisoned.identities?.map((identity) => {
      if (!isEncryptedCredentialPlaceholder(identity.password)) return identity;
      const preferredIdentity = preferredIdentities.get(identity.id);
      const healed = healPoisonedCredential(
        preferredIdentity,
        preferredIdentity?.password,
        fallbackIdentities.get(identity.id)?.password
      );
      if (healed !== void 0) return { ...identity, password: healed };
      const next = { ...identity };
      delete next.password;
      return next;
    });
    const preferredProfiles = new Map((preferred.proxyProfiles ?? []).map((profile) => [profile.id, profile]));
    const fallbackProfiles = new Map((fallback?.proxyProfiles ?? []).map((profile) => [profile.id, profile]));
    const proxyProfiles = poisoned.proxyProfiles?.map((profile) => {
      if (!isEncryptedCredentialPlaceholder(profile.config.password)) return profile;
      const preferredProfile = preferredProfiles.get(profile.id);
      const healed = healPoisonedCredential(
        preferredProfile,
        preferredProfile?.config.password,
        fallbackProfiles.get(profile.id)?.config.password
      );
      if (healed !== void 0) {
        return { ...profile, config: { ...profile.config, password: healed } };
      }
      const { password: _removed, ...configRest } = profile.config;
      return { ...profile, config: configRest };
    });
    const preferredGroupConfigs = new Map((preferred.groupConfigs ?? []).map((config) => [config.path, config]));
    const fallbackGroupConfigs = new Map((fallback?.groupConfigs ?? []).map((config) => [config.path, config]));
    const groupConfigs = poisoned.groupConfigs?.map((config) => {
      const preferredConfig = preferredGroupConfigs.get(config.path);
      const fallbackConfig = fallbackGroupConfigs.get(config.path);
      const next = { ...config };
      let changed = false;
      if (isEncryptedCredentialPlaceholder(next.password)) {
        const healed = healPoisonedCredential(
          preferredConfig,
          preferredConfig?.password,
          fallbackConfig?.password
        );
        if (healed !== void 0) next.password = healed;
        else delete next.password;
        changed = true;
      }
      if (isEncryptedCredentialPlaceholder(next.telnetPassword)) {
        const healed = healPoisonedCredential(
          preferredConfig,
          preferredConfig?.telnetPassword,
          fallbackConfig?.telnetPassword
        );
        if (healed !== void 0) next.telnetPassword = healed;
        else delete next.telnetPassword;
        changed = true;
      }
      if (next.proxyConfig && isEncryptedCredentialPlaceholder(next.proxyConfig.password)) {
        const healed = healPoisonedCredential(
          preferredConfig,
          preferredConfig?.proxyConfig?.password,
          fallbackConfig?.proxyConfig?.password
        );
        if (healed !== void 0) {
          next.proxyConfig = { ...next.proxyConfig, password: healed };
        } else {
          const { password: _removed, ...proxyRest } = next.proxyConfig;
          next.proxyConfig = proxyRest;
        }
        changed = true;
      }
      return changed ? next : config;
    });
    return {
      ...poisoned,
      hosts,
      keys,
      identities: identities ?? poisoned.identities,
      proxyProfiles: proxyProfiles ?? poisoned.proxyProfiles,
      groupConfigs: groupConfigs ?? poisoned.groupConfigs
    };
  };

  // ../../../root/.cache/netcatty-ios/upstream-v1.2.3/domain/syncGuards.ts
  var CHECKED_ENTITIES = CLOUD_SYNC_PAYLOAD_ENTITY_KEYS;
  var BULK_SHRINK_RATIO = 0.5;
  var BULK_SHRINK_MIN_ABSOLUTE = 3;
  var LARGE_SHRINK_ABSOLUTE = 10;
  function countOf(p, key) {
    const v = p[key];
    return Array.isArray(v) ? v.length : 0;
  }
  function detectSuspiciousShrink(outgoing, base, remote) {
    const reference = base ?? remote ?? null;
    const viaRemote = !base && !!remote;
    if (!reference) return { suspicious: false };
    for (const entityType of CHECKED_ENTITIES) {
      const baseCount = countOf(reference, entityType);
      const outgoingCount = countOf(outgoing, entityType);
      const lost = baseCount - outgoingCount;
      if (lost <= 0) continue;
      if (entityType === "groupConfigs" && outgoingCount === 0 && baseCount > 0 && CHECKED_ENTITIES.some((other) => other !== entityType && countOf(outgoing, other) > 0)) {
        return {
          suspicious: true,
          reason: lost >= LARGE_SHRINK_ABSOLUTE ? "large-shrink" : "bulk-shrink",
          entityType,
          baseCount,
          outgoingCount,
          lost,
          ...viaRemote ? { viaRemote: true } : {}
        };
      }
      if (lost >= LARGE_SHRINK_ABSOLUTE) {
        return {
          suspicious: true,
          reason: "large-shrink",
          entityType,
          baseCount,
          outgoingCount,
          lost,
          ...viaRemote ? { viaRemote: true } : {}
        };
      }
      if (baseCount > 0 && lost / baseCount >= BULK_SHRINK_RATIO && lost >= BULK_SHRINK_MIN_ABSOLUTE) {
        return {
          suspicious: true,
          reason: "bulk-shrink",
          entityType,
          baseCount,
          outgoingCount,
          lost,
          ...viaRemote ? { viaRemote: true } : {}
        };
      }
    }
    return { suspicious: false };
  }

  // ../../../root/.cache/netcatty-ios/upstream-v1.2.3/domain/convergentSync/types.ts
  var ConvergentSyncInvariantError = class extends Error {
    constructor(message) {
      super(message);
      this.name = "ConvergentSyncInvariantError";
    }
  };

  // ../../../root/.cache/netcatty-ios/upstream-v1.2.3/domain/convergentSync/record.ts
  function createEmptyRecord() {
    return {};
  }
  function getOwnRecordValue(record, key) {
    return Object.prototype.hasOwnProperty.call(record, key) ? record[key] : void 0;
  }
  function setOwnRecordValue(record, key, value) {
    Object.defineProperty(record, key, {
      configurable: true,
      enumerable: true,
      value,
      writable: true
    });
  }

  // ../../../root/.cache/netcatty-ios/upstream-v1.2.3/domain/convergentSync/clock.ts
  function compareStrings(left, right) {
    if (left < right) return -1;
    if (left > right) return 1;
    return 0;
  }
  function compareDots(left, right) {
    const deviceOrder = compareStrings(left.deviceId, right.deviceId);
    return deviceOrder !== 0 ? deviceOrder : left.counter - right.counter;
  }
  function dotKey(dot) {
    return `${dot.deviceId}:${dot.counter}`;
  }
  function mergeVersionVectors(left, right) {
    const merged = {};
    const deviceIds = /* @__PURE__ */ new Set([...Object.keys(left), ...Object.keys(right)]);
    for (const deviceId of [...deviceIds].sort()) {
      const counter = Math.max(
        getOwnRecordValue(left, deviceId) ?? 0,
        getOwnRecordValue(right, deviceId) ?? 0
      );
      if (counter > 0) setOwnRecordValue(merged, deviceId, counter);
    }
    return merged;
  }
  function versionVectorDominates(candidate, expected) {
    return Object.keys(expected).every(
      (deviceId) => (getOwnRecordValue(candidate, deviceId) ?? 0) >= (getOwnRecordValue(expected, deviceId) ?? 0)
    );
  }
  function compareHybridLogicalClocks(left, right) {
    if (left.wallTime !== right.wallTime) return left.wallTime - right.wallTime;
    return left.logical - right.logical;
  }
  function maxHybridLogicalClock(left, right) {
    return compareHybridLogicalClocks(left, right) >= 0 ? { ...left } : { ...right };
  }
  function tickHybridLogicalClock(current, now) {
    const safeNow = Number.isFinite(now) ? Math.max(0, Math.floor(now)) : 0;
    if (!Number.isSafeInteger(safeNow)) {
      throw new ConvergentSyncInvariantError("Hybrid logical clock wall time is out of range");
    }
    if (safeNow > current.wallTime) {
      return { wallTime: safeNow, logical: 0 };
    }
    if (current.logical >= Number.MAX_SAFE_INTEGER) {
      throw new ConvergentSyncInvariantError("Hybrid logical clock counter exhausted");
    }
    return { wallTime: current.wallTime, logical: current.logical + 1 };
  }

  // ../../../root/.cache/netcatty-ios/upstream-v1.2.3/domain/convergentSync/json.ts
  function isJsonValue(value) {
    if (value === null || typeof value === "string" || typeof value === "boolean") {
      return true;
    }
    if (typeof value === "number") return Number.isFinite(value);
    if (Array.isArray(value)) return value.every(isJsonValue);
    if (!value || typeof value !== "object") return false;
    return Object.values(value).every(isJsonValue);
  }
  function normalizeJsonValue(value) {
    const serialized = JSON.stringify(value);
    if (serialized === void 0) {
      throw new TypeError("Value cannot be represented as JSON");
    }
    const normalized = JSON.parse(serialized);
    if (!isJsonValue(normalized)) {
      throw new TypeError("Value cannot be represented as JSON");
    }
    return normalized;
  }
  function cloneJson(value) {
    if (Array.isArray(value)) {
      return value.map((item) => cloneJson(item));
    }
    if (value && typeof value === "object") {
      return Object.fromEntries(
        Object.entries(value).map(([key, nested]) => [key, cloneJson(nested)])
      );
    }
    return value;
  }
  function canonicalizeJson(value) {
    if (Array.isArray(value)) {
      return value.map((item) => canonicalizeJson(item));
    }
    if (value && typeof value === "object") {
      return Object.fromEntries(
        Object.keys(value).sort().map((key) => [key, canonicalizeJson(value[key])])
      );
    }
    return value;
  }
  function canonicalJsonString(value) {
    return JSON.stringify(canonicalizeJson(value));
  }
  function jsonValuesEqual(left, right) {
    return canonicalJsonString(left) === canonicalJsonString(right);
  }

  // ../../../root/.cache/netcatty-ios/upstream-v1.2.3/domain/convergentSync/register.ts
  function isTombstoneCandidate(candidate) {
    return candidate.tombstone === true;
  }
  function cloneCandidate(candidate) {
    const base = {
      dot: {
        deviceId: candidate.dot.deviceId,
        counter: candidate.dot.counter
      },
      context: candidate.context.map((dot) => ({
        deviceId: dot.deviceId,
        counter: dot.counter
      })),
      hlc: {
        wallTime: candidate.hlc.wallTime,
        logical: candidate.hlc.logical
      }
    };
    if (isTombstoneCandidate(candidate)) {
      return { ...base, tombstone: true };
    }
    return { ...base, value: cloneJson(candidate.value) };
  }
  function createRegisterCandidate(options) {
    const base = {
      dot: {
        deviceId: options.dot.deviceId,
        counter: options.dot.counter
      },
      context: options.context.map((dot) => ({
        deviceId: dot.deviceId,
        counter: dot.counter
      })),
      hlc: {
        wallTime: options.hlc.wallTime,
        logical: options.hlc.logical
      }
    };
    if (options.tombstone) {
      if (options.value !== void 0) {
        throw new ConvergentSyncInvariantError("A tombstone candidate cannot contain a value");
      }
      return { ...base, tombstone: true };
    }
    if (options.value === void 0) {
      throw new ConvergentSyncInvariantError("A non-tombstone candidate requires a value");
    }
    return { ...base, value: cloneJson(options.value) };
  }
  function canonicalContext(context) {
    return JSON.stringify(
      context.map((dot) => ({ deviceId: dot.deviceId, counter: dot.counter })).sort(compareDots)
    );
  }
  function candidateFingerprint(candidate) {
    return JSON.stringify({
      dot: {
        deviceId: candidate.dot.deviceId,
        counter: candidate.dot.counter
      },
      context: canonicalContext(candidate.context),
      hlc: {
        wallTime: candidate.hlc.wallTime,
        logical: candidate.hlc.logical
      },
      tombstone: isTombstoneCandidate(candidate),
      value: isTombstoneCandidate(candidate) ? void 0 : canonicalJsonString(candidate.value)
    });
  }
  function assertEquivalentCandidates(left, right) {
    if (candidateFingerprint(left) !== candidateFingerprint(right)) {
      throw new ConvergentSyncInvariantError(
        `Dot ${dotKey(left.dot)} has conflicting candidate payloads`
      );
    }
  }
  function candidateDominates(winner, candidate) {
    return winner.context.some((dot) => dotKey(dot) === dotKey(candidate.dot));
  }
  function registerCausalContext(register) {
    const context = /* @__PURE__ */ new Map();
    const observe = (dot) => {
      context.set(dotKey(dot), {
        deviceId: dot.deviceId,
        counter: dot.counter
      });
    };
    for (const candidate of register?.candidates ?? []) {
      candidate.context.forEach(observe);
      observe(candidate.dot);
    }
    return [...context.values()].sort(compareDots);
  }
  function compareRegisterCandidates(left, right) {
    const leftTombstone = isTombstoneCandidate(left);
    const rightTombstone = isTombstoneCandidate(right);
    if (leftTombstone !== rightTombstone) return leftTombstone ? -1 : 1;
    const clockOrder = compareHybridLogicalClocks(left.hlc, right.hlc);
    if (clockOrder !== 0) return clockOrder;
    const deviceOrder = compareStrings(left.dot.deviceId, right.dot.deviceId);
    if (deviceOrder !== 0) return deviceOrder;
    return left.dot.counter - right.dot.counter;
  }
  function compareCandidatesByDot(left, right) {
    return compareDots(left.dot, right.dot);
  }
  function selectRegisterWinner(register) {
    if (!register || register.candidates.length === 0) return void 0;
    return register.candidates.reduce(
      (winner, candidate) => compareRegisterCandidates(candidate, winner) > 0 ? candidate : winner
    );
  }
  function mergeMultiValueRegisters(left, right) {
    const leftCandidates = left?.candidates ?? [];
    const rightCandidates = right?.candidates ?? [];
    const leftContext = registerCausalContext(left);
    const rightContext = registerCausalContext(right);
    const leftByDot = new Map(leftCandidates.map((candidate) => [dotKey(candidate.dot), candidate]));
    const rightByDot = new Map(rightCandidates.map((candidate) => [dotKey(candidate.dot), candidate]));
    const candidates = [];
    for (const key of /* @__PURE__ */ new Set([...leftByDot.keys(), ...rightByDot.keys()])) {
      const leftCandidate = leftByDot.get(key);
      const rightCandidate = rightByDot.get(key);
      if (leftCandidate && rightCandidate) {
        assertEquivalentCandidates(leftCandidate, rightCandidate);
        candidates.push(cloneCandidate(leftCandidate));
      } else if (leftCandidate && !rightContext.some((dot) => dotKey(dot) === dotKey(leftCandidate.dot))) {
        candidates.push(cloneCandidate(leftCandidate));
      } else if (rightCandidate && !leftContext.some((dot) => dotKey(dot) === dotKey(rightCandidate.dot))) {
        candidates.push(cloneCandidate(rightCandidate));
      }
    }
    const maximal = candidates.filter(
      (candidate, index) => !candidates.some(
        (other, otherIndex) => index !== otherIndex && candidateDominates(other, candidate)
      )
    );
    if (maximal.length === 0) return void 0;
    maximal.sort(compareCandidatesByDot);
    return { candidates: maximal };
  }
  function registerHasConflict(register) {
    if (register.candidates.length < 2) return false;
    const distinctValues = new Set(
      register.candidates.map(
        (candidate) => isTombstoneCandidate(candidate) ? "<tombstone>" : canonicalJsonString(candidate.value)
      )
    );
    return distinctValues.size > 1;
  }

  // ../../../root/.cache/netcatty-ios/upstream-v1.2.3/domain/convergentSync/registerId.ts
  function registerId(address) {
    switch (address.kind) {
      case "entity-presence":
        return JSON.stringify([address.kind, address.collection, address.entityId]);
      case "entity-position":
        return JSON.stringify([address.kind, address.collection, address.entityId]);
      case "entity-field":
        return JSON.stringify([
          address.kind,
          address.collection,
          address.entityId,
          address.field
        ]);
      case "setting":
        return JSON.stringify([address.kind, ...address.path]);
      case "string-entry-presence":
        return JSON.stringify([address.kind, address.collection, address.value]);
      case "string-entry-position":
        return JSON.stringify([address.kind, address.collection, address.value]);
    }
  }

  // ../../../root/.cache/netcatty-ios/upstream-v1.2.3/domain/convergentSync/serialization.ts
  function isRecord(value) {
    return Boolean(value) && typeof value === "object" && !Array.isArray(value);
  }
  function assertNonNegativeInteger(value, label) {
    if (!Number.isSafeInteger(value) || value < 0) {
      throw new ConvergentSyncInvariantError(`${label} must be a non-negative integer`);
    }
  }
  function assertPositiveInteger(value, label) {
    if (!Number.isSafeInteger(value) || value <= 0) {
      throw new ConvergentSyncInvariantError(`${label} must be a positive integer`);
    }
  }
  function assertNonEmptyKey(value, label) {
    if (value.length === 0) {
      throw new ConvergentSyncInvariantError(`${label} must not be empty`);
    }
  }
  function assertVersionVector(value, label) {
    if (!isRecord(value)) {
      throw new ConvergentSyncInvariantError(`${label} must be an object`);
    }
    for (const [deviceId, counter] of Object.entries(value)) {
      assertNonEmptyKey(deviceId, `${label} device ID`);
      assertPositiveInteger(counter, `${label}.${deviceId}`);
    }
  }
  function assertDotOrigins(value, vector) {
    if (!isRecord(value)) {
      throw new ConvergentSyncInvariantError("dotOrigins must be an object");
    }
    for (const [deviceId, origins] of Object.entries(value)) {
      assertNonEmptyKey(deviceId, "dotOrigins device ID");
      if (!isRecord(origins)) {
        throw new ConvergentSyncInvariantError(`dotOrigins.${deviceId} must be an object`);
      }
      const vectorCounter = getOwnRecordValue(vector, deviceId);
      if (!vectorCounter || Object.keys(origins).length !== vectorCounter) {
        throw new ConvergentSyncInvariantError(
          `dotOrigins.${deviceId} must cover every counter in the state vector`
        );
      }
      for (let counter = 1; counter <= vectorCounter; counter += 1) {
        const origin = getOwnRecordValue(origins, String(counter));
        if (typeof origin !== "string" || origin.length === 0) {
          throw new ConvergentSyncInvariantError(
            `dotOrigins.${deviceId}.${counter} must contain a register identity`
          );
        }
      }
    }
    for (const deviceId of Object.keys(vector)) {
      if (!Object.hasOwn(value, deviceId)) {
        throw new ConvergentSyncInvariantError(
          `dotOrigins.${deviceId} must cover every counter in the state vector`
        );
      }
    }
  }
  function assertClock(value, label) {
    if (!isRecord(value)) {
      throw new ConvergentSyncInvariantError(`${label} must be an object`);
    }
    assertNonNegativeInteger(value.wallTime, `${label}.wallTime`);
    assertNonNegativeInteger(value.logical, `${label}.logical`);
  }
  function assertCoveredDot(value, state, label) {
    if (!isRecord(value)) {
      throw new ConvergentSyncInvariantError(`${label} must be a dot`);
    }
    if (typeof value.deviceId !== "string" || value.deviceId.length === 0) {
      throw new ConvergentSyncInvariantError(`${label}.deviceId must not be empty`);
    }
    assertPositiveInteger(value.counter, `${label}.counter`);
    if ((getOwnRecordValue(state.vector, value.deviceId) ?? 0) < value.counter) {
      throw new ConvergentSyncInvariantError(`${label} is not covered by the state vector`);
    }
  }
  function recordVectorWitness(witnessedDots, dot) {
    const counters = witnessedDots.get(dot.deviceId) ?? /* @__PURE__ */ new Set();
    counters.add(dot.counter);
    witnessedDots.set(dot.deviceId, counters);
  }
  function assertDotOrigin(state, dot, expectedRegisterId, label) {
    const deviceOrigins = getOwnRecordValue(state.dotOrigins, dot.deviceId);
    const origin = deviceOrigins ? getOwnRecordValue(deviceOrigins, String(dot.counter)) : void 0;
    if (origin !== expectedRegisterId) {
      throw new ConvergentSyncInvariantError(
        `${label} is assigned to a different register origin`
      );
    }
  }
  function assertVectorIsExactlyWitnessed(vector, witnessedDots) {
    for (const [deviceId, counter] of Object.entries(vector)) {
      const counters = witnessedDots.get(deviceId);
      if (!counters || counters.size !== counter || !counters.has(counter)) {
        throw new ConvergentSyncInvariantError(
          `vector.${deviceId} is not witnessed by retained candidate dots and contexts`
        );
      }
    }
  }
  function assertCandidate(value, state, label, registerIdentity, globalDots, witnessedDots, contextReferences) {
    if (!isRecord(value)) {
      throw new ConvergentSyncInvariantError(`${label} must contain a dot`);
    }
    const candidateDot = value.dot;
    assertCoveredDot(candidateDot, state, `${label}.dot`);
    assertDotOrigin(state, candidateDot, registerIdentity, `${label}.dot`);
    if (!Array.isArray(value.context)) {
      throw new ConvergentSyncInvariantError(`${label}.context must be an array of dots`);
    }
    const contextKeys = /* @__PURE__ */ new Set();
    value.context.forEach((contextDot, index) => {
      const contextLabel = `${label}.context[${index}]`;
      assertCoveredDot(contextDot, state, contextLabel);
      assertDotOrigin(state, contextDot, registerIdentity, contextLabel);
      const contextKey = dotKey(contextDot);
      if (contextKeys.has(contextKey)) {
        throw new ConvergentSyncInvariantError(`${label}.context contains duplicate dot ${contextKey}`);
      }
      if (contextKey === dotKey(candidateDot)) {
        throw new ConvergentSyncInvariantError(`${label}.context must not contain its own dot`);
      }
      if (contextDot.deviceId === candidateDot.deviceId && contextDot.counter >= candidateDot.counter) {
        throw new ConvergentSyncInvariantError(`${contextLabel} must precede its own device dot`);
      }
      contextKeys.add(contextKey);
      contextReferences.push({ key: contextKey, label: contextLabel, registerIdentity });
      recordVectorWitness(witnessedDots, contextDot);
    });
    const deviceId = candidateDot.deviceId;
    assertClock(value.hlc, `${label}.hlc`);
    const candidateClock = value.hlc;
    if (compareHybridLogicalClocks(candidateClock, state.hlc) > 0) {
      throw new ConvergentSyncInvariantError(`${label}.hlc exceeds the state clock`);
    }
    if (value.tombstone !== void 0 && value.tombstone !== false && value.tombstone !== true) {
      throw new ConvergentSyncInvariantError(`${label}.tombstone must be a boolean`);
    }
    const tombstone = value.tombstone === true;
    if (!tombstone && !isJsonValue(value.value)) {
      throw new ConvergentSyncInvariantError(`${label}.value must be valid JSON`);
    }
    if (tombstone && Object.prototype.hasOwnProperty.call(value, "value")) {
      throw new ConvergentSyncInvariantError(`${label} tombstones must not contain a value`);
    }
    const key = dotKey({ deviceId, counter: candidateDot.counter });
    const previousLocation = globalDots.get(key);
    if (previousLocation) {
      throw new ConvergentSyncInvariantError(
        `Dot ${key} is reused by ${previousLocation.candidateLabel} and ${label}`
      );
    }
    globalDots.set(key, { candidateLabel: label, registerIdentity });
    recordVectorWitness(witnessedDots, candidateDot);
  }
  function assertRegister(value, state, label, registerIdentity, globalDots, witnessedDots, contextReferences, valueValidator) {
    if (!isRecord(value) || !Array.isArray(value.candidates) || value.candidates.length === 0) {
      throw new ConvergentSyncInvariantError(`${label} must contain at least one candidate`);
    }
    value.candidates.forEach((candidate, index) => {
      const candidateLabel = `${label}.candidates[${index}]`;
      assertCandidate(
        candidate,
        state,
        candidateLabel,
        registerIdentity,
        globalDots,
        witnessedDots,
        contextReferences
      );
      valueValidator?.(candidate, candidateLabel);
    });
  }
  function assertPresenceCandidate(candidate, label) {
    if (!isTombstoneCandidate(candidate) && candidate.value !== true) {
      throw new ConvergentSyncInvariantError(`${label} presence values must be true`);
    }
  }
  function assertPositionCandidate(candidate, label) {
    if (!isTombstoneCandidate(candidate) && typeof candidate.value !== "string" && typeof candidate.value !== "number") {
      throw new ConvergentSyncInvariantError(`${label} position must be a string or number`);
    }
  }
  function encodeSettingPath(path) {
    if (path.length === 0 || path.some((segment) => segment.length === 0)) {
      throw new ConvergentSyncInvariantError("Setting paths require non-empty segments");
    }
    return `/${path.map((segment) => segment.replaceAll("~", "~0").replaceAll("/", "~1")).join("/")}`;
  }
  function decodeSettingPath(encoded) {
    if (!encoded.startsWith("/") || encoded.length === 1) {
      throw new ConvergentSyncInvariantError(`Invalid encoded setting path: ${encoded}`);
    }
    const path = encoded.slice(1).split("/").map(
      (segment) => segment.replaceAll("~1", "/").replaceAll("~0", "~")
    );
    if (encodeSettingPath(path) !== encoded) {
      throw new ConvergentSyncInvariantError(`Non-canonical setting path: ${encoded}`);
    }
    return path;
  }
  function assertValidConvergentSyncState(value) {
    if (!isRecord(value) || value.schemaVersion !== 2) {
      throw new ConvergentSyncInvariantError("Expected convergent sync schema version 2");
    }
    assertVersionVector(value.vector, "vector");
    assertDotOrigins(value.dotOrigins, value.vector);
    assertClock(value.hlc, "hlc");
    if (!isRecord(value.collections) || !isRecord(value.settings) || !isRecord(value.stringCollections)) {
      throw new ConvergentSyncInvariantError("Collections, settings, and stringCollections must be objects");
    }
    const state = value;
    const globalDots = /* @__PURE__ */ new Map();
    const witnessedDots = /* @__PURE__ */ new Map();
    const contextReferences = [];
    for (const [collectionName, collection] of Object.entries(state.collections)) {
      assertNonEmptyKey(collectionName, "Collection name");
      if (!isRecord(collection) || !isRecord(collection.entities)) {
        throw new ConvergentSyncInvariantError(`Collection ${collectionName} must contain entities`);
      }
      for (const [entityId4, entity] of Object.entries(collection.entities)) {
        assertNonEmptyKey(entityId4, `Entity ID in ${collectionName}`);
        if (!isRecord(entity) || !isRecord(entity.fields)) {
          throw new ConvergentSyncInvariantError(`Entity ${collectionName}/${entityId4} is invalid`);
        }
        const entityLabel = `collections.${collectionName}.${entityId4}`;
        assertRegister(
          entity.presence,
          state,
          `${entityLabel}.presence`,
          registerId({ kind: "entity-presence", collection: collectionName, entityId: entityId4 }),
          globalDots,
          witnessedDots,
          contextReferences,
          assertPresenceCandidate
        );
        if (entity.position !== void 0) {
          assertRegister(
            entity.position,
            state,
            `${entityLabel}.position`,
            registerId({ kind: "entity-position", collection: collectionName, entityId: entityId4 }),
            globalDots,
            witnessedDots,
            contextReferences,
            assertPositionCandidate
          );
        }
        for (const [field, register] of Object.entries(entity.fields)) {
          assertNonEmptyKey(field, `${entityLabel} field`);
          if (field === "id") {
            throw new ConvergentSyncInvariantError(`${entityLabel} must not store structural ID as a field`);
          }
          assertRegister(
            register,
            state,
            `${entityLabel}.fields.${field}`,
            registerId({ kind: "entity-field", collection: collectionName, entityId: entityId4, field }),
            globalDots,
            witnessedDots,
            contextReferences
          );
        }
      }
    }
    for (const [encodedPath, register] of Object.entries(state.settings)) {
      decodeSettingPath(encodedPath);
      assertRegister(
        register,
        state,
        `settings.${encodedPath}`,
        registerId({ kind: "setting", path: decodeSettingPath(encodedPath) }),
        globalDots,
        witnessedDots,
        contextReferences
      );
    }
    for (const [collectionName, collection] of Object.entries(state.stringCollections)) {
      assertNonEmptyKey(collectionName, "String collection name");
      if (!isRecord(collection) || !isRecord(collection.entries)) {
        throw new ConvergentSyncInvariantError(`String collection ${collectionName} must contain entries`);
      }
      for (const [entryValue, entry] of Object.entries(collection.entries)) {
        assertNonEmptyKey(entryValue, `Entry value in ${collectionName}`);
        if (!isRecord(entry)) {
          throw new ConvergentSyncInvariantError(`String entry ${collectionName}/${entryValue} is invalid`);
        }
        const entryLabel = `stringCollections.${collectionName}.${entryValue}`;
        assertRegister(
          entry.presence,
          state,
          `${entryLabel}.presence`,
          registerId({
            kind: "string-entry-presence",
            collection: collectionName,
            value: entryValue
          }),
          globalDots,
          witnessedDots,
          contextReferences,
          assertPresenceCandidate
        );
        if (entry.position !== void 0) {
          assertRegister(
            entry.position,
            state,
            `${entryLabel}.position`,
            registerId({
              kind: "string-entry-position",
              collection: collectionName,
              value: entryValue
            }),
            globalDots,
            witnessedDots,
            contextReferences,
            assertPositionCandidate
          );
        }
      }
    }
    for (const reference of contextReferences) {
      const retainedLocation = globalDots.get(reference.key);
      if (retainedLocation) {
        const location = retainedLocation.registerIdentity === reference.registerIdentity ? "the same register" : "another register";
        throw new ConvergentSyncInvariantError(
          `${reference.label} references candidate dot ${reference.key} retained in ${location}`
        );
      }
    }
    assertVectorIsExactlyWitnessed(state.vector, witnessedDots);
  }
  function sortRecord(record, clone) {
    return Object.fromEntries(
      Object.keys(record).sort().map((key) => [key, clone(record[key])])
    );
  }
  function canonicalCandidate(candidate) {
    const base = {
      dot: {
        deviceId: candidate.dot.deviceId,
        counter: candidate.dot.counter
      },
      context: candidate.context.map((dot) => ({
        deviceId: dot.deviceId,
        counter: dot.counter
      })).sort(compareDots),
      hlc: {
        wallTime: candidate.hlc.wallTime,
        logical: candidate.hlc.logical
      }
    };
    if (isTombstoneCandidate(candidate)) return { ...base, tombstone: true };
    return { ...base, value: canonicalizeJson(cloneJson(candidate.value)) };
  }
  function canonicalRegister(register) {
    return {
      candidates: register.candidates.map(canonicalCandidate).sort(compareCandidatesByDot)
    };
  }
  function canonicalEntity(entity) {
    return {
      presence: canonicalRegister(entity.presence),
      ...entity.position ? { position: canonicalRegister(entity.position) } : {},
      fields: sortRecord(entity.fields, canonicalRegister)
    };
  }
  function canonicalCollection(collection) {
    return { entities: sortRecord(collection.entities, canonicalEntity) };
  }
  function canonicalStringEntry(entry) {
    return {
      presence: canonicalRegister(entry.presence),
      ...entry.position ? { position: canonicalRegister(entry.position) } : {}
    };
  }
  function canonicalStringCollection(collection) {
    return { entries: sortRecord(collection.entries, canonicalStringEntry) };
  }
  function canonicalDotOrigins(origins) {
    return Object.fromEntries(
      Object.keys(origins).sort().map((deviceId) => [
        deviceId,
        Object.fromEntries(
          Object.entries(origins[deviceId]).sort(([left], [right]) => Number(left) - Number(right))
        )
      ])
    );
  }
  function canonicalizeConvergentSyncState(state) {
    assertValidConvergentSyncState(state);
    return {
      schemaVersion: 2,
      vector: sortRecord(state.vector, (counter) => counter),
      dotOrigins: canonicalDotOrigins(state.dotOrigins),
      hlc: {
        wallTime: state.hlc.wallTime,
        logical: state.hlc.logical
      },
      collections: sortRecord(state.collections, canonicalCollection),
      settings: sortRecord(state.settings, canonicalRegister),
      stringCollections: sortRecord(state.stringCollections, canonicalStringCollection)
    };
  }

  // ../../../root/.cache/netcatty-ios/upstream-v1.2.3/domain/convergentSync/state.ts
  function createConvergentSyncState() {
    return {
      schemaVersion: 2,
      vector: createEmptyRecord(),
      dotOrigins: createEmptyRecord(),
      hlc: { wallTime: 0, logical: 0 },
      collections: createEmptyRecord(),
      settings: createEmptyRecord(),
      stringCollections: createEmptyRecord()
    };
  }
  function requireNonEmpty(value, label) {
    if (value.length === 0) {
      throw new ConvergentSyncInvariantError(`${label} must not be empty`);
    }
  }
  function writeRegister(state, deviceId, now, registerIdentity, currentRegister, value, tombstone = false) {
    requireNonEmpty(deviceId, "Device ID");
    const context = registerCausalContext(currentRegister);
    const currentCounter = getOwnRecordValue(state.vector, deviceId) ?? 0;
    if (currentCounter >= Number.MAX_SAFE_INTEGER) {
      throw new ConvergentSyncInvariantError(`Device counter exhausted for ${deviceId}`);
    }
    const counter = currentCounter + 1;
    const dot = { deviceId, counter };
    setOwnRecordValue(state.vector, deviceId, counter);
    const deviceOrigins = getOwnRecordValue(state.dotOrigins, deviceId) ?? createEmptyRecord();
    setOwnRecordValue(deviceOrigins, String(counter), registerIdentity);
    setOwnRecordValue(state.dotOrigins, deviceId, deviceOrigins);
    state.hlc = tickHybridLogicalClock(state.hlc, now);
    return {
      candidates: [createRegisterCandidate({
        dot,
        context,
        hlc: state.hlc,
        value,
        tombstone
      })]
    };
  }
  function candidateValueEquals(register, value) {
    const winner = selectRegisterWinner(register);
    return Boolean(winner) && !isTombstoneCandidate(winner) && jsonValuesEqual(winner.value, value);
  }
  function registerIsPresent(register) {
    const winner = selectRegisterWinner(register);
    return Boolean(winner) && !isTombstoneCandidate(winner);
  }
  function ensureCollection(state, collectionName) {
    requireNonEmpty(collectionName, "Collection name");
    const existing = getOwnRecordValue(state.collections, collectionName);
    if (existing) return existing;
    const collection = { entities: createEmptyRecord() };
    setOwnRecordValue(state.collections, collectionName, collection);
    return collection;
  }
  function ensureEntity(state, collectionName, entityId4) {
    requireNonEmpty(entityId4, "Entity ID");
    const collection = ensureCollection(state, collectionName);
    const existing = getOwnRecordValue(collection.entities, entityId4);
    if (existing) return { entity: existing, created: false };
    const entity = {
      // Filled before the batch is returned and validated.
      presence: { candidates: [] },
      fields: createEmptyRecord()
    };
    setOwnRecordValue(collection.entities, entityId4, entity);
    return { entity, created: true };
  }
  function ensureStringCollection(state, collectionName) {
    requireNonEmpty(collectionName, "String collection name");
    const existing = getOwnRecordValue(state.stringCollections, collectionName);
    if (existing) return existing;
    const collection = { entries: createEmptyRecord() };
    setOwnRecordValue(state.stringCollections, collectionName, collection);
    return collection;
  }
  function ensureStringEntry(state, collectionName, value) {
    requireNonEmpty(value, "String collection value");
    const collection = ensureStringCollection(state, collectionName);
    const existing = getOwnRecordValue(collection.entries, value);
    if (existing) return { entry: existing, created: false };
    const entry = { presence: { candidates: [] } };
    setOwnRecordValue(collection.entries, value, entry);
    return { entry, created: true };
  }
  function applyEntityUpsert(state, deviceId, mutation, now) {
    const structuralId = mutation.value.id;
    if (structuralId !== void 0 && structuralId !== mutation.entityId) {
      throw new ConvergentSyncInvariantError("Entity value ID must match its structural ID");
    }
    const { entity, created } = ensureEntity(
      state,
      mutation.collection,
      mutation.entityId
    );
    const presenceRegisterId = registerId({
      kind: "entity-presence",
      collection: mutation.collection,
      entityId: mutation.entityId
    });
    const positionRegisterId = registerId({
      kind: "entity-position",
      collection: mutation.collection,
      entityId: mutation.entityId
    });
    let changed = created || !registerIsPresent(entity.presence) || registerHasConflict(entity.presence);
    const incomingFields = Object.fromEntries(
      Object.entries(mutation.value).filter(([field]) => field !== "id")
    );
    const fieldNames = /* @__PURE__ */ new Set([
      ...Object.keys(entity.fields),
      ...Object.keys(incomingFields)
    ]);
    for (const field of [...fieldNames].sort()) {
      requireNonEmpty(field, "Entity field");
      const fieldRegisterId = registerId({
        kind: "entity-field",
        collection: mutation.collection,
        entityId: mutation.entityId,
        field
      });
      const incoming = getOwnRecordValue(incomingFields, field);
      const currentRegister = getOwnRecordValue(entity.fields, field);
      if (incoming === void 0) {
        const winner = selectRegisterWinner(currentRegister);
        if (winner && !isTombstoneCandidate(winner)) {
          setOwnRecordValue(
            entity.fields,
            field,
            writeRegister(
              state,
              deviceId,
              now,
              fieldRegisterId,
              currentRegister,
              void 0,
              true
            )
          );
          changed = true;
        }
      } else if (!currentRegister || registerHasConflict(currentRegister) || !candidateValueEquals(currentRegister, incoming)) {
        setOwnRecordValue(
          entity.fields,
          field,
          writeRegister(
            state,
            deviceId,
            now,
            fieldRegisterId,
            currentRegister,
            incoming
          )
        );
        changed = true;
      }
    }
    if (mutation.position !== void 0 && (!entity.position || registerHasConflict(entity.position) || !candidateValueEquals(entity.position, mutation.position))) {
      entity.position = writeRegister(
        state,
        deviceId,
        now,
        positionRegisterId,
        entity.position,
        mutation.position
      );
      changed = true;
    }
    if (changed) {
      entity.presence = writeRegister(
        state,
        deviceId,
        now,
        presenceRegisterId,
        entity.presence,
        true
      );
    }
  }
  function applyEntityFieldMutation(state, deviceId, mutation, now) {
    requireNonEmpty(mutation.field, "Entity field");
    if (mutation.field === "id") {
      throw new ConvergentSyncInvariantError("Entity IDs are structural and cannot be field registers");
    }
    const collection = getOwnRecordValue(state.collections, mutation.collection);
    const existingEntity = collection ? getOwnRecordValue(collection.entities, mutation.entityId) : void 0;
    if (mutation.kind === "entity-field-delete" && !existingEntity) return;
    const { entity } = ensureEntity(state, mutation.collection, mutation.entityId);
    const fieldRegisterId = registerId({
      kind: "entity-field",
      collection: mutation.collection,
      entityId: mutation.entityId,
      field: mutation.field
    });
    const presenceRegisterId = registerId({
      kind: "entity-presence",
      collection: mutation.collection,
      entityId: mutation.entityId
    });
    const currentRegister = getOwnRecordValue(entity.fields, mutation.field);
    const currentWinner = selectRegisterWinner(currentRegister);
    if (mutation.kind === "entity-field-delete") {
      if (!currentWinner || isTombstoneCandidate(currentWinner)) return;
      setOwnRecordValue(
        entity.fields,
        mutation.field,
        writeRegister(
          state,
          deviceId,
          now,
          fieldRegisterId,
          currentRegister,
          void 0,
          true
        )
      );
      if (registerIsPresent(entity.presence)) {
        entity.presence = writeRegister(
          state,
          deviceId,
          now,
          presenceRegisterId,
          entity.presence,
          true
        );
      }
      return;
    }
    if ((!currentRegister || !registerHasConflict(currentRegister)) && candidateValueEquals(currentRegister, mutation.value)) {
      return;
    }
    setOwnRecordValue(
      entity.fields,
      mutation.field,
      writeRegister(
        state,
        deviceId,
        now,
        fieldRegisterId,
        currentRegister,
        mutation.value
      )
    );
    entity.presence = writeRegister(
      state,
      deviceId,
      now,
      presenceRegisterId,
      entity.presence,
      true
    );
  }
  function settingPathIsPrefix(prefix, path) {
    return prefix.length <= path.length && prefix.every((segment, index) => segment === path[index]);
  }
  function settingPathsOverlap(left, right) {
    return settingPathIsPrefix(left, right) || settingPathIsPrefix(right, left);
  }
  function tombstoneRelatedSettingPaths(state, deviceId, path, now, includeAncestors) {
    const encodedPath = encodeSettingPath(path);
    for (const otherEncodedPath of Object.keys(state.settings).sort()) {
      if (otherEncodedPath === encodedPath) continue;
      const otherPath = decodeSettingPath(otherEncodedPath);
      const isRelated = includeAncestors ? settingPathsOverlap(path, otherPath) : settingPathIsPrefix(path, otherPath);
      if (!isRelated) continue;
      const register = getOwnRecordValue(state.settings, otherEncodedPath);
      const winner = selectRegisterWinner(register);
      if (!winner || isTombstoneCandidate(winner)) continue;
      setOwnRecordValue(
        state.settings,
        otherEncodedPath,
        writeRegister(
          state,
          deviceId,
          now,
          registerId({ kind: "setting", path: otherPath }),
          register,
          void 0,
          true
        )
      );
    }
  }
  function writeSettingRegister(state, deviceId, path, now, value, tombstone = false) {
    tombstoneRelatedSettingPaths(state, deviceId, path, now, !tombstone);
    const encodedPath = encodeSettingPath(path);
    const currentRegister = getOwnRecordValue(state.settings, encodedPath);
    const currentWinner = selectRegisterWinner(currentRegister);
    if (currentRegister && !registerHasConflict(currentRegister) && (tombstone && currentWinner && isTombstoneCandidate(currentWinner) || !tombstone && value !== void 0 && candidateValueEquals(currentRegister, value))) {
      return;
    }
    setOwnRecordValue(
      state.settings,
      encodedPath,
      writeRegister(
        state,
        deviceId,
        now,
        registerId({ kind: "setting", path }),
        currentRegister,
        value,
        tombstone
      )
    );
  }
  function findEntity(state, collectionName, entityId4) {
    const collection = getOwnRecordValue(state.collections, collectionName);
    return collection ? getOwnRecordValue(collection.entities, entityId4) : void 0;
  }
  function findStringEntry(state, collectionName, value) {
    const collection = getOwnRecordValue(state.stringCollections, collectionName);
    return collection ? getOwnRecordValue(collection.entries, value) : void 0;
  }
  function getRegisterAtAddress(state, address) {
    switch (address.kind) {
      case "entity-presence":
        return findEntity(state, address.collection, address.entityId)?.presence;
      case "entity-position":
        return findEntity(state, address.collection, address.entityId)?.position;
      case "entity-field": {
        const entity = findEntity(state, address.collection, address.entityId);
        return entity ? getOwnRecordValue(entity.fields, address.field) : void 0;
      }
      case "setting":
        return getOwnRecordValue(state.settings, encodeSettingPath(address.path));
      case "string-entry-presence":
        return findStringEntry(state, address.collection, address.value)?.presence;
      case "string-entry-position":
        return findStringEntry(state, address.collection, address.value)?.position;
    }
  }
  function setRegisterAtAddress(state, address, register) {
    switch (address.kind) {
      case "entity-presence":
        ensureEntity(state, address.collection, address.entityId).entity.presence = register;
        break;
      case "entity-position":
        ensureEntity(state, address.collection, address.entityId).entity.position = register;
        break;
      case "entity-field":
        requireNonEmpty(address.field, "Entity field");
        setOwnRecordValue(
          ensureEntity(state, address.collection, address.entityId).entity.fields,
          address.field,
          register
        );
        break;
      case "setting":
        setOwnRecordValue(state.settings, encodeSettingPath(address.path), register);
        break;
      case "string-entry-presence":
        ensureStringEntry(state, address.collection, address.value).entry.presence = register;
        break;
      case "string-entry-position":
        ensureStringEntry(state, address.collection, address.value).entry.position = register;
        break;
    }
  }
  function applyMutation(state, deviceId, mutation, now) {
    switch (mutation.kind) {
      case "entity-upsert":
        applyEntityUpsert(state, deviceId, mutation, now);
        break;
      case "entity-field-set":
      case "entity-field-delete":
        applyEntityFieldMutation(state, deviceId, mutation, now);
        break;
      case "entity-delete": {
        const { entity } = ensureEntity(state, mutation.collection, mutation.entityId);
        entity.presence = writeRegister(
          state,
          deviceId,
          now,
          registerId({
            kind: "entity-presence",
            collection: mutation.collection,
            entityId: mutation.entityId
          }),
          entity.presence,
          void 0,
          true
        );
        break;
      }
      case "setting-set":
        writeSettingRegister(
          state,
          deviceId,
          mutation.path,
          now,
          mutation.value
        );
        break;
      case "setting-delete":
        writeSettingRegister(
          state,
          deviceId,
          mutation.path,
          now,
          void 0,
          true
        );
        break;
      case "string-entry-add": {
        const { entry, created } = ensureStringEntry(state, mutation.collection, mutation.value);
        let changed = created || !registerIsPresent(entry.presence) || registerHasConflict(entry.presence);
        if (mutation.position !== void 0 && (!entry.position || registerHasConflict(entry.position) || !candidateValueEquals(entry.position, mutation.position))) {
          entry.position = writeRegister(
            state,
            deviceId,
            now,
            registerId({
              kind: "string-entry-position",
              collection: mutation.collection,
              value: mutation.value
            }),
            entry.position,
            mutation.position
          );
          changed = true;
        }
        if (changed) {
          entry.presence = writeRegister(
            state,
            deviceId,
            now,
            registerId({
              kind: "string-entry-presence",
              collection: mutation.collection,
              value: mutation.value
            }),
            entry.presence,
            true
          );
        }
        break;
      }
      case "string-entry-delete": {
        requireNonEmpty(mutation.collection, "String collection name");
        requireNonEmpty(mutation.value, "String collection value");
        const collection = getOwnRecordValue(
          state.stringCollections,
          mutation.collection
        );
        const entry = collection ? getOwnRecordValue(collection.entries, mutation.value) : void 0;
        if (!entry || !registerIsPresent(entry.presence)) break;
        entry.presence = writeRegister(
          state,
          deviceId,
          now,
          registerId({
            kind: "string-entry-presence",
            collection: mutation.collection,
            value: mutation.value
          }),
          entry.presence,
          void 0,
          true
        );
        break;
      }
      case "resolve-register": {
        const currentRegister = getRegisterAtAddress(state, mutation.address);
        if (!currentRegister) {
          throw new ConvergentSyncInvariantError("Cannot resolve a register that does not exist");
        }
        if (mutation.tombstone && mutation.value !== void 0) {
          throw new ConvergentSyncInvariantError("A tombstone resolution cannot contain a value");
        }
        if (!mutation.tombstone && mutation.value === void 0) {
          throw new ConvergentSyncInvariantError("A value resolution requires a value");
        }
        if (mutation.address.kind === "setting") {
          writeSettingRegister(
            state,
            deviceId,
            mutation.address.path,
            now,
            mutation.value,
            mutation.tombstone === true
          );
          break;
        }
        setRegisterAtAddress(
          state,
          mutation.address,
          writeRegister(
            state,
            deviceId,
            now,
            registerId(mutation.address),
            currentRegister,
            mutation.value,
            mutation.tombstone === true
          )
        );
        break;
      }
    }
  }
  function applyConvergentMutations(state, deviceId, mutations, now) {
    assertValidConvergentSyncState(state);
    requireNonEmpty(deviceId, "Device ID");
    const next = canonicalizeConvergentSyncState(state);
    for (const mutation of mutations) applyMutation(next, deviceId, mutation, now);
    assertValidConvergentSyncState(next);
    return canonicalizeConvergentSyncState(next);
  }
  function mergeRecord(left, right, merge) {
    const result = createEmptyRecord();
    const keys = /* @__PURE__ */ new Set([...Object.keys(left), ...Object.keys(right)]);
    for (const key of [...keys].sort()) {
      const merged = merge(
        getOwnRecordValue(left, key),
        getOwnRecordValue(right, key)
      );
      if (merged !== void 0) setOwnRecordValue(result, key, merged);
    }
    return result;
  }
  function mergeDotOrigins(left, right) {
    return mergeRecord(
      left,
      right,
      (leftDevice, rightDevice) => mergeRecord(
        leftDevice ?? createEmptyRecord(),
        rightDevice ?? createEmptyRecord(),
        (leftOrigin, rightOrigin) => {
          if (leftOrigin && rightOrigin && leftOrigin !== rightOrigin) {
            throw new ConvergentSyncInvariantError(
              `Dot origin mismatch: ${leftOrigin} !== ${rightOrigin}`
            );
          }
          return leftOrigin ?? rightOrigin;
        }
      )
    );
  }
  function mergeConvergentSyncStates(left, right) {
    assertValidConvergentSyncState(left);
    assertValidConvergentSyncState(right);
    const mergeRegister = (leftRegister, rightRegister) => mergeMultiValueRegisters(
      leftRegister,
      rightRegister
    );
    const collections = mergeRecord(
      left.collections,
      right.collections,
      (leftCollection, rightCollection) => {
        const entities = mergeRecord(
          leftCollection?.entities ?? {},
          rightCollection?.entities ?? {},
          (leftEntity, rightEntity) => {
            const presence = mergeRegister(leftEntity?.presence, rightEntity?.presence);
            if (!presence) return void 0;
            const position = mergeRegister(leftEntity?.position, rightEntity?.position);
            const fields = mergeRecord(
              leftEntity?.fields ?? {},
              rightEntity?.fields ?? {},
              mergeRegister
            );
            return { presence, ...position ? { position } : {}, fields };
          }
        );
        return Object.keys(entities).length > 0 ? { entities } : void 0;
      }
    );
    const settings = mergeRecord(left.settings, right.settings, mergeRegister);
    const stringCollections = mergeRecord(
      left.stringCollections,
      right.stringCollections,
      (leftCollection, rightCollection) => {
        const entries = mergeRecord(
          leftCollection?.entries ?? {},
          rightCollection?.entries ?? {},
          (leftEntry, rightEntry) => {
            const presence = mergeRegister(leftEntry?.presence, rightEntry?.presence);
            if (!presence) return void 0;
            const position = mergeRegister(leftEntry?.position, rightEntry?.position);
            return { presence, ...position ? { position } : {} };
          }
        );
        return Object.keys(entries).length > 0 ? { entries } : void 0;
      }
    );
    const merged = {
      schemaVersion: 2,
      vector: mergeVersionVectors(left.vector, right.vector),
      dotOrigins: mergeDotOrigins(left.dotOrigins, right.dotOrigins),
      hlc: maxHybridLogicalClock(left.hlc, right.hlc),
      collections,
      settings,
      stringCollections
    };
    assertValidConvergentSyncState(merged);
    return canonicalizeConvergentSyncState(merged);
  }
  function comparePositions(left, right) {
    if (left === void 0 && right === void 0) return 0;
    if (left === void 0) return 1;
    if (right === void 0) return -1;
    if (typeof left === "number" && typeof right === "number") return left - right;
    if (typeof left === "number") return -1;
    if (typeof right === "number") return 1;
    return compareStrings(left, right);
  }
  function materializedValue(register) {
    const winner = selectRegisterWinner(register);
    if (!winner || isTombstoneCandidate(winner)) return void 0;
    return cloneJson(winner.value);
  }
  function conflictCandidate(candidate, selectedDot, settingPath) {
    return {
      dot: {
        deviceId: candidate.dot.deviceId,
        counter: candidate.dot.counter
      },
      hlc: {
        wallTime: candidate.hlc.wallTime,
        logical: candidate.hlc.logical
      },
      tombstone: isTombstoneCandidate(candidate),
      ...!isTombstoneCandidate(candidate) ? { value: cloneJson(candidate.value) } : {},
      ...settingPath ? { settingPath: [...settingPath] } : {},
      selected: dotKey(candidate.dot) === selectedDot
    };
  }
  function maybeRecordConflict(conflicts, address, register) {
    if (!register || !registerHasConflict(register)) return;
    const winner = selectRegisterWinner(register);
    if (!winner) return;
    conflicts.push({
      address,
      candidates: [...register.candidates].sort(compareCandidatesByDot).map((candidate) => conflictCandidate(candidate, dotKey(winner.dot)))
    });
  }
  function addressSortKey(address) {
    switch (address.kind) {
      case "entity-presence":
        return `0:${address.collection}:${address.entityId}:0`;
      case "entity-position":
        return `0:${address.collection}:${address.entityId}:1`;
      case "entity-field":
        return `0:${address.collection}:${address.entityId}:2:${address.field}`;
      case "setting":
        return `1:0:${encodeSettingPath(address.path)}`;
      case "setting-structure":
        return `1:1:${address.paths.map(encodeSettingPath).join("|")}`;
      case "string-entry-presence":
        return `2:${address.collection}:${address.value}:0`;
      case "string-entry-position":
        return `2:${address.collection}:${address.value}:1`;
    }
  }
  function setNestedSetting(root, path, value) {
    let target = root;
    for (const segment of path.slice(0, -1)) {
      const existing = getOwnRecordValue(target, segment);
      if (existing === void 0) {
        const nested = createEmptyRecord();
        setOwnRecordValue(target, segment, nested);
        target = nested;
      } else if (existing && typeof existing === "object" && !Array.isArray(existing)) {
        target = existing;
      } else {
        throw new ConvergentSyncInvariantError(
          `Setting path ${encodeSettingPath(path)} overlaps an atomic parent value`
        );
      }
    }
    setOwnRecordValue(target, path[path.length - 1], cloneJson(value));
  }
  function selectMaterializedSettingEntries(entries) {
    const selectedPaths = /* @__PURE__ */ new Set();
    const selectedPrefixes = /* @__PURE__ */ new Set();
    const prioritized = [...entries].sort((left, right) => {
      const candidateOrder = compareRegisterCandidates(right.winner, left.winner);
      return candidateOrder !== 0 ? candidateOrder : compareStrings(left.encodedPath, right.encodedPath);
    });
    for (const entry of prioritized) {
      const hasSelectedAncestor = entry.path.slice(0, -1).some(
        (_, index) => selectedPaths.has(encodeSettingPath(entry.path.slice(0, index + 1)))
      );
      const hasSelectedDescendant = selectedPrefixes.has(entry.encodedPath);
      if (hasSelectedAncestor || hasSelectedDescendant) continue;
      selectedPaths.add(entry.encodedPath);
      for (let length = 1; length < entry.path.length; length += 1) {
        selectedPrefixes.add(encodeSettingPath(entry.path.slice(0, length)));
      }
    }
    return selectedPaths;
  }
  function recordSettingStructureConflicts(entries, selectedPaths, conflicts) {
    const byEncodedPath = new Map(entries.map((entry) => [entry.encodedPath, entry]));
    const groups = /* @__PURE__ */ new Map();
    for (const entry of entries) {
      let rootPath = entry.encodedPath;
      for (let length = 1; length < entry.path.length; length += 1) {
        const ancestor = encodeSettingPath(entry.path.slice(0, length));
        if (byEncodedPath.has(ancestor)) {
          rootPath = ancestor;
          break;
        }
      }
      const group = groups.get(rootPath) ?? [];
      group.push(entry);
      groups.set(rootPath, group);
    }
    for (const rootPath of [...groups.keys()].sort()) {
      const group = groups.get(rootPath);
      if (!group || group.length < 2) continue;
      group.sort((left, right) => compareStrings(left.encodedPath, right.encodedPath));
      conflicts.push({
        address: {
          kind: "setting-structure",
          paths: group.map((entry) => [...entry.path])
        },
        candidates: group.flatMap(
          (entry) => [...entry.register.candidates].sort(compareCandidatesByDot).map((candidate) => conflictCandidate(
            candidate,
            selectedPaths.has(entry.encodedPath) ? dotKey(entry.winner.dot) : "",
            entry.path
          ))
        )
      });
    }
  }
  function materializeSettings(state, settings, conflicts) {
    const activeEntries = [];
    for (const encodedPath of Object.keys(state.settings).sort()) {
      const register = getOwnRecordValue(state.settings, encodedPath);
      if (!register) continue;
      const path = decodeSettingPath(encodedPath);
      maybeRecordConflict(conflicts, { kind: "setting", path }, register);
      const winner = selectRegisterWinner(register);
      if (!winner || isTombstoneCandidate(winner)) continue;
      activeEntries.push({
        encodedPath,
        path,
        register,
        winner,
        value: cloneJson(winner.value)
      });
    }
    const selectedPaths = selectMaterializedSettingEntries(activeEntries);
    recordSettingStructureConflicts(activeEntries, selectedPaths, conflicts);
    for (const entry of activeEntries) {
      if (selectedPaths.has(entry.encodedPath)) {
        setNestedSetting(settings, entry.path, entry.value);
      }
    }
  }
  function materializeConvergentSyncState(state) {
    assertValidConvergentSyncState(state);
    const collections = createEmptyRecord();
    const settings = createEmptyRecord();
    const stringCollections = createEmptyRecord();
    const conflicts = [];
    for (const collectionName of Object.keys(state.collections).sort()) {
      const materializedEntities = [];
      const collection = getOwnRecordValue(state.collections, collectionName);
      if (!collection) continue;
      for (const entityId4 of Object.keys(collection.entities).sort()) {
        const entity = getOwnRecordValue(collection.entities, entityId4);
        if (!entity) continue;
        maybeRecordConflict(conflicts, {
          kind: "entity-presence",
          collection: collectionName,
          entityId: entityId4
        }, entity.presence);
        if (!registerIsPresent(entity.presence)) continue;
        maybeRecordConflict(conflicts, {
          kind: "entity-position",
          collection: collectionName,
          entityId: entityId4
        }, entity.position);
        for (const field of Object.keys(entity.fields).sort()) {
          maybeRecordConflict(conflicts, {
            kind: "entity-field",
            collection: collectionName,
            entityId: entityId4,
            field
          }, getOwnRecordValue(entity.fields, field));
        }
        const value = { id: entityId4 };
        for (const field of Object.keys(entity.fields).sort()) {
          const fieldValue = materializedValue(getOwnRecordValue(entity.fields, field));
          if (fieldValue !== void 0) setOwnRecordValue(value, field, fieldValue);
        }
        const rawPosition = materializedValue(entity.position);
        const position = typeof rawPosition === "string" || typeof rawPosition === "number" ? rawPosition : void 0;
        materializedEntities.push({ id: entityId4, position, value });
      }
      materializedEntities.sort(
        (left, right) => comparePositions(left.position, right.position) || compareStrings(left.id, right.id)
      );
      setOwnRecordValue(
        collections,
        collectionName,
        materializedEntities.map((entity) => entity.value)
      );
    }
    materializeSettings(state, settings, conflicts);
    for (const collectionName of Object.keys(state.stringCollections).sort()) {
      const entries = [];
      const collection = getOwnRecordValue(state.stringCollections, collectionName);
      if (!collection) continue;
      for (const value of Object.keys(collection.entries).sort()) {
        const entry = getOwnRecordValue(collection.entries, value);
        if (!entry) continue;
        maybeRecordConflict(conflicts, {
          kind: "string-entry-presence",
          collection: collectionName,
          value
        }, entry.presence);
        if (!registerIsPresent(entry.presence)) continue;
        maybeRecordConflict(conflicts, {
          kind: "string-entry-position",
          collection: collectionName,
          value
        }, entry.position);
        const rawPosition = materializedValue(entry.position);
        const position = typeof rawPosition === "string" || typeof rawPosition === "number" ? rawPosition : void 0;
        entries.push({ value, position });
      }
      entries.sort(
        (left, right) => comparePositions(left.position, right.position) || compareStrings(left.value, right.value)
      );
      setOwnRecordValue(
        stringCollections,
        collectionName,
        entries.map((entry) => entry.value)
      );
    }
    conflicts.sort(
      (left, right) => compareStrings(addressSortKey(left.address), addressSortKey(right.address))
    );
    return { collections, settings, stringCollections, conflicts };
  }

  // ../../../root/.cache/netcatty-ios/upstream-v1.2.3/domain/convergentSync/payload.ts
  var CONVERGENT_ENTITY_COLLECTIONS = [
    "hosts",
    "keys",
    "identities",
    "proxyProfiles",
    "snippets",
    "notes",
    "portForwardingRules",
    "browserBookmarks",
    "groupConfigs",
    "monitorPanels"
  ];
  var CONVERGENT_STRING_COLLECTIONS = [
    "customGroups",
    "snippetPackages",
    "noteGroups"
  ];
  var ENTITY_COLLECTION_SET = new Set(CONVERGENT_ENTITY_COLLECTIONS);
  var STRING_COLLECTION_SET = new Set(CONVERGENT_STRING_COLLECTIONS);
  function isRecord2(value) {
    return Boolean(value) && typeof value === "object" && !Array.isArray(value);
  }
  function toJsonValue(value, label) {
    try {
      return normalizeJsonValue(value);
    } catch {
      throw new Error(`${label} contains a value that cannot be represented as JSON`);
    }
  }
  function entityId2(collection, value) {
    const raw = collection === "groupConfigs" ? value.path : value.id;
    if (typeof raw !== "string" || raw.length === 0) {
      throw new Error(`${collection} contains an entity without a stable identifier`);
    }
    return raw;
  }
  function entityJson(collection, value) {
    const id = entityId2(collection, value);
    const json = toJsonValue(value, `${collection}/${id}`);
    if (!isRecord2(json)) throw new Error(`${collection}/${id} must be a JSON object`);
    return {
      ...json,
      id
    };
  }
  function payloadEntityValues(payload, collection) {
    const values = payload[collection];
    return Array.isArray(values) ? values : [];
  }
  function payloadStringValues(payload, collection) {
    const values = payload[collection];
    return Array.isArray(values) ? values.filter((value) => typeof value === "string") : [];
  }
  function appendSettingMutations(value, path, mutations) {
    if (isRecord2(value) && Object.keys(value).length > 0) {
      for (const key of Object.keys(value).sort()) {
        appendSettingMutations(value[key], [...path, key], mutations);
      }
      return;
    }
    if (path.length === 0 || value === void 0) return;
    mutations.push({
      kind: "setting-set",
      path,
      value: toJsonValue(value, `settings.${path.join(".")}`)
    });
  }
  function syncPayloadToConvergentMutations(payload) {
    const sanitized = withHostsSanitizedForSync(payload);
    const mutations = [];
    for (const collection of CONVERGENT_ENTITY_COLLECTIONS) {
      payloadEntityValues(sanitized, collection).forEach((value, position) => {
        const id = entityId2(collection, value);
        mutations.push({
          kind: "entity-upsert",
          collection,
          entityId: id,
          value: entityJson(collection, value),
          position
        });
      });
    }
    for (const collection of CONVERGENT_STRING_COLLECTIONS) {
      payloadStringValues(sanitized, collection).forEach((value, position) => {
        mutations.push({ kind: "string-entry-add", collection, value, position });
      });
    }
    appendSettingMutations(sanitized.settings, [], mutations);
    return mutations;
  }
  function createConvergentSyncStateFromPayload(payload, deviceId, now) {
    return applyConvergentMutations(
      createConvergentSyncState(),
      deviceId,
      syncPayloadToConvergentMutations(payload),
      now
    );
  }
  function requireKnownCollections(state) {
    for (const collection of Object.keys(state.collections)) {
      if (!ENTITY_COLLECTION_SET.has(collection)) {
        throw new Error(`Unsupported convergent entity collection: ${collection}`);
      }
    }
    for (const collection of Object.keys(state.stringCollections)) {
      if (!STRING_COLLECTION_SET.has(collection)) {
        throw new Error(`Unsupported convergent string collection: ${collection}`);
      }
    }
  }
  function collectionValues(collections, collection) {
    return collections[collection] ?? [];
  }
  function typedCollection(collections, collection) {
    return collectionValues(collections, collection);
  }
  function materializeSyncPayloadFromConvergentState(state, options) {
    requireKnownCollections(state);
    const materialized = materializeConvergentSyncState(state);
    const groupConfigs = collectionValues(materialized.collections, "groupConfigs").map((value) => {
      const { id: _id, ...groupConfig } = value;
      return groupConfig;
    });
    const settings = Object.keys(materialized.settings).length > 0 ? materialized.settings : void 0;
    return {
      hosts: typedCollection(materialized.collections, "hosts"),
      keys: typedCollection(materialized.collections, "keys"),
      identities: typedCollection(materialized.collections, "identities"),
      proxyProfiles: typedCollection(materialized.collections, "proxyProfiles"),
      monitorPanels: typedCollection(materialized.collections, "monitorPanels"),
      snippets: typedCollection(materialized.collections, "snippets"),
      customGroups: materialized.stringCollections.customGroups ?? [],
      snippetPackages: materialized.stringCollections.snippetPackages ?? [],
      notes: typedCollection(materialized.collections, "notes"),
      noteGroups: materialized.stringCollections.noteGroups ?? [],
      portForwardingRules: typedCollection(materialized.collections, "portForwardingRules"),
      browserBookmarks: typedCollection(materialized.collections, "browserBookmarks"),
      groupConfigs,
      settings,
      syncedAt: options.syncedAt,
      ...options.syncMeta ? { syncMeta: options.syncMeta } : {},
      ...options.aiSessions !== void 0 ? { aiSessions: options.aiSessions } : {},
      // Preserve explicit empty bundles so lifecycle materializations (conflict
      // resolve / downgrade) can clear or re-upload sidecars rather than omit
      // the field and look like a legacy payload.
      ...options.pluginSidecars && Array.isArray(options.pluginSidecars.entries) ? {
        pluginSidecars: {
          version: 1,
          entries: options.pluginSidecars.entries
        }
      } : {}
    };
  }
  function materializedEntity(payload, collection, id) {
    if (!ENTITY_COLLECTION_SET.has(collection)) return void 0;
    const values = payloadEntityValues(payload, collection);
    return values.find((value) => entityId2(collection, value) === id);
  }
  function nestedSetting(payload, path) {
    let value = payload.settings;
    for (const segment of path) {
      if (!isRecord2(value) || !Object.prototype.hasOwnProperty.call(value, segment)) return void 0;
      value = value[segment];
    }
    return value;
  }
  function stableUnknown(value) {
    if (Array.isArray(value)) return value.map(stableUnknown);
    if (isRecord2(value)) {
      return Object.fromEntries(
        Object.keys(value).sort().map((key) => [key, stableUnknown(value[key])])
      );
    }
    return value;
  }
  function materializedCloudFingerprint(payload) {
    return JSON.stringify(stableUnknown({
      ...Object.fromEntries(
        CONVERGENT_ENTITY_COLLECTIONS.map((collection) => [
          collection,
          payloadEntityValues(payload, collection)
        ])
      ),
      ...Object.fromEntries(
        CONVERGENT_STRING_COLLECTIONS.map((collection) => [
          collection,
          payloadStringValues(payload, collection)
        ])
      ),
      settings: payload.settings ?? {}
    }));
  }
  function assertMaterializedPayloadMatchesState(state, payload) {
    const expected = materializeSyncPayloadFromConvergentState(state, { syncedAt: 0 });
    if (materializedCloudFingerprint(expected) !== materializedCloudFingerprint(payload)) {
      throw new Error("Convergent envelope does not match its materialized v1 snapshot");
    }
  }
  function compactRegister(register, materializedValue2, allowMaterializedValue = false) {
    const winner = selectRegisterWinner(register);
    return {
      candidates: register.candidates.map((candidate) => {
        const base = {
          dot: { ...candidate.dot },
          context: candidate.context.map((dot) => ({ ...dot })),
          hlc: { ...candidate.hlc }
        };
        if (isTombstoneCandidate(candidate)) return { ...base, tombstone: true };
        if (allowMaterializedValue && winner && dotKey(candidate.dot) === dotKey(winner.dot) && isJsonValue(materializedValue2) && jsonValuesEqual(candidate.value, materializedValue2)) {
          return { ...base, materialized: true };
        }
        return { ...base, value: cloneJson(candidate.value) };
      })
    };
  }
  function createConvergentSyncEnvelope(state, materializedPayload) {
    const canonical = canonicalizeConvergentSyncState(state);
    requireKnownCollections(canonical);
    assertMaterializedPayloadMatchesState(canonical, materializedPayload);
    const collections = createEmptyRecord();
    for (const [collectionName, collection] of Object.entries(canonical.collections)) {
      const entities = createEmptyRecord();
      for (const [id, entity] of Object.entries(collection.entities)) {
        const materialized = materializedEntity(materializedPayload, collectionName, id);
        const fields = createEmptyRecord();
        for (const [field, register] of Object.entries(entity.fields)) {
          setOwnRecordValue(fields, field, compactRegister(register, materialized?.[field], true));
        }
        setOwnRecordValue(entities, id, {
          presence: compactRegister(entity.presence),
          ...entity.position ? { position: compactRegister(entity.position) } : {},
          fields
        });
      }
      setOwnRecordValue(collections, collectionName, { entities });
    }
    const settings = createEmptyRecord();
    for (const [encodedPath, register] of Object.entries(canonical.settings)) {
      setOwnRecordValue(settings, encodedPath, compactRegister(
        register,
        nestedSetting(materializedPayload, decodeSettingPath(encodedPath)),
        true
      ));
    }
    const stringCollections = createEmptyRecord();
    for (const [collectionName, collection] of Object.entries(canonical.stringCollections)) {
      const entries = createEmptyRecord();
      for (const [value, entry] of Object.entries(collection.entries)) {
        setOwnRecordValue(entries, value, {
          presence: compactRegister(entry.presence),
          ...entry.position ? { position: compactRegister(entry.position) } : {}
        });
      }
      setOwnRecordValue(stringCollections, collectionName, { entries });
    }
    return {
      schemaVersion: 2,
      encoding: "materialized-winner-v1",
      state: {
        vector: Object.fromEntries(Object.entries(canonical.vector)),
        dotOrigins: Object.fromEntries(
          Object.entries(canonical.dotOrigins).map(([deviceId, origins]) => [deviceId, { ...origins }])
        ),
        hlc: { ...canonical.hlc },
        collections,
        settings,
        stringCollections
      }
    };
  }
  function hydrateRegister(register, materializedValue2, label) {
    if (!register || !Array.isArray(register.candidates) || register.candidates.length === 0) {
      throw new Error(`${label} has no candidates`);
    }
    return {
      candidates: register.candidates.map((candidate, index) => {
        const candidateLabel = `${label}.candidates[${index}]`;
        const base = {
          dot: { ...candidate.dot },
          context: candidate.context.map((dot) => ({ ...dot })),
          hlc: { ...candidate.hlc }
        };
        if (candidate.tombstone !== void 0 && candidate.tombstone !== true && candidate.tombstone !== false) {
          throw new Error(`${candidateLabel} has an invalid tombstone marker`);
        }
        if ("materialized" in candidate && candidate.materialized !== void 0 && candidate.materialized !== true) {
          throw new Error(`${candidateLabel} has an invalid materialized marker`);
        }
        if (candidate.tombstone === true) {
          if ("materialized" in candidate || "value" in candidate) {
            throw new Error(`${candidateLabel} tombstone contains a value marker`);
          }
          return { ...base, tombstone: true };
        }
        if ("materialized" in candidate && candidate.materialized === true) {
          if ("value" in candidate || !isJsonValue(materializedValue2)) {
            throw new Error(`${candidateLabel} cannot reconstruct its materialized value`);
          }
          return { ...base, value: cloneJson(materializedValue2) };
        }
        if (!("value" in candidate) || !isJsonValue(candidate.value)) {
          throw new Error(`${candidateLabel} is missing a JSON value`);
        }
        return { ...base, value: cloneJson(candidate.value) };
      })
    };
  }
  function envelopeState(value) {
    if (!isRecord2(value)) throw new Error("Convergent sync envelope state is invalid");
    return value;
  }
  function hydrateConvergentSyncEnvelope(envelope, materializedPayload) {
    if (!envelope || envelope.schemaVersion !== 2 || envelope.encoding !== "materialized-winner-v1") {
      throw new Error("Unsupported convergent sync envelope");
    }
    const encoded = envelopeState(envelope.state);
    const collections = createEmptyRecord();
    for (const [collectionName, collection] of Object.entries(encoded.collections ?? {})) {
      if (!ENTITY_COLLECTION_SET.has(collectionName) || !isRecord2(collection?.entities)) {
        throw new Error(`Unsupported or invalid convergent collection: ${collectionName}`);
      }
      const entities = createEmptyRecord();
      for (const [id, entity] of Object.entries(collection.entities)) {
        if (!isRecord2(entity) || !isRecord2(entity.fields)) {
          throw new Error(`Invalid convergent entity: ${collectionName}/${id}`);
        }
        const materialized = materializedEntity(materializedPayload, collectionName, id);
        const fields = createEmptyRecord();
        for (const [field, register] of Object.entries(entity.fields)) {
          setOwnRecordValue(fields, field, hydrateRegister(
            register,
            materialized?.[field],
            `${collectionName}/${id}/${field}`
          ));
        }
        setOwnRecordValue(entities, id, {
          presence: hydrateRegister(entity.presence, true, `${collectionName}/${id}/presence`),
          ...entity.position ? { position: hydrateRegister(entity.position, void 0, `${collectionName}/${id}/position`) } : {},
          fields
        });
      }
      setOwnRecordValue(collections, collectionName, { entities });
    }
    const settings = createEmptyRecord();
    for (const [path, register] of Object.entries(encoded.settings ?? {})) {
      setOwnRecordValue(settings, path, hydrateRegister(
        register,
        nestedSetting(materializedPayload, decodeSettingPath(path)),
        `settings/${path}`
      ));
    }
    const stringCollections = createEmptyRecord();
    for (const [collectionName, collection] of Object.entries(encoded.stringCollections ?? {})) {
      if (!STRING_COLLECTION_SET.has(collectionName) || !isRecord2(collection?.entries)) {
        throw new Error(`Unsupported or invalid convergent string collection: ${collectionName}`);
      }
      const entries = createEmptyRecord();
      for (const [value, entry] of Object.entries(collection.entries)) {
        if (!isRecord2(entry)) throw new Error(`Invalid convergent string entry: ${collectionName}/${value}`);
        setOwnRecordValue(entries, value, {
          presence: hydrateRegister(entry.presence, true, `${collectionName}/${value}/presence`),
          ...entry.position ? { position: hydrateRegister(entry.position, void 0, `${collectionName}/${value}/position`) } : {}
        });
      }
      setOwnRecordValue(stringCollections, collectionName, { entries });
    }
    const state = {
      schemaVersion: 2,
      vector: encoded.vector,
      dotOrigins: encoded.dotOrigins,
      hlc: encoded.hlc,
      collections,
      settings,
      stringCollections
    };
    assertValidConvergentSyncState(state);
    const canonical = canonicalizeConvergentSyncState(state);
    assertMaterializedPayloadMatchesState(canonical, materializedPayload);
    return canonical;
  }
  function withConvergentSyncEnvelope(state, options) {
    const payload = materializeSyncPayloadFromConvergentState(state, options);
    return {
      ...payload,
      convergentSync: createConvergentSyncEnvelope(state, payload)
    };
  }
  function validateConvergentSyncPayload(meta, payload) {
    const schemaVersion = meta.syncSchemaVersion;
    if (schemaVersion === void 0) {
      if (payload.convergentSync !== void 0) {
        throw new Error("Convergent sync envelope is present without schema metadata");
      }
      return null;
    }
    if (schemaVersion !== 2) {
      throw new Error(`Unsupported sync schema version: ${String(schemaVersion)}`);
    }
    if (!payload.convergentSync) {
      throw new Error("Sync schema v2 payload is missing its convergent envelope");
    }
    return hydrateConvergentSyncEnvelope(payload.convergentSync, payload);
  }
  function stripConvergentSyncEnvelope(payload) {
    const { convergentSync: _convergentSync, ...legacyPayload } = payload;
    return legacyPayload;
  }

  // ../../../root/.cache/netcatty-ios/upstream-v1.2.3/domain/convergentSync/legacy.ts
  function isRecord3(value) {
    return Boolean(value) && typeof value === "object" && !Array.isArray(value);
  }
  function stableValue(value) {
    if (Array.isArray(value)) return value.map(stableValue);
    if (isRecord3(value)) {
      return Object.fromEntries(
        Object.keys(value).sort().map((key) => [key, stableValue(value[key])])
      );
    }
    return value;
  }
  function fingerprint3(value) {
    return JSON.stringify(stableValue(value));
  }
  function hasDefinedOwnProperty(payload, property) {
    const record = payload;
    return Object.prototype.hasOwnProperty.call(record, property) && record[property] !== void 0;
  }
  function normalizedEntityValue(collection, id, value) {
    try {
      const normalized = normalizeJsonValue({ ...value, id });
      if (!isRecord3(normalized)) throw new TypeError("Entity is not an object");
      return normalized;
    } catch {
      throw new Error(`${collection}/${id} contains a value that cannot be represented as JSON`);
    }
  }
  function entityId3(collection, value) {
    const id = collection === "groupConfigs" ? value.path : value.id;
    return typeof id === "string" && id.length > 0 ? id : void 0;
  }
  function entityMap2(payload, collection) {
    const values = payload[collection];
    const result = /* @__PURE__ */ new Map();
    if (!Array.isArray(values)) return result;
    for (const value of values) {
      if (!isRecord3(value)) continue;
      const id = entityId3(collection, value);
      if (id) result.set(id, value);
    }
    return result;
  }
  function stringSet(payload, collection) {
    const values = payload[collection];
    return new Set(Array.isArray(values) ? values.filter((value) => typeof value === "string") : []);
  }
  function positionMap(values) {
    const positions = /* @__PURE__ */ new Map();
    let position = 0;
    for (const value of values) {
      positions.set(value, position);
      position += 1;
    }
    return positions;
  }
  function flattenSettings(value, path = [], output = /* @__PURE__ */ new Map()) {
    if (isRecord3(value) && Object.keys(value).length > 0) {
      for (const key of Object.keys(value).sort()) {
        flattenSettings(value[key], [...path, key], output);
      }
    } else if (path.length > 0 && value !== void 0) {
      output.set(encodeSettingPath(path), { path, value });
    }
    return output;
  }
  function cloudSyncPayloadsEqual(left, right) {
    const project = (payload) => {
      const sanitized = withHostsSanitizedForSync(payload);
      return {
        ...Object.fromEntries(
          [...CONVERGENT_ENTITY_COLLECTIONS, ...CONVERGENT_STRING_COLLECTIONS].map((key) => [key, sanitized[key] ?? []])
        ),
        settings: sanitized.settings ?? {},
        aiSessions: sanitized.aiSessions ?? [],
        // Plugin sidecars are host-owned opaque data on the encrypted blob and
        // must participate in migration freshness / equality checks.
        pluginSidecars: sanitized.pluginSidecars ?? { version: 1, entries: [] }
      };
    };
    return fingerprint3(project(left)) === fingerprint3(project(right));
  }
  function diffLegacySyncPayload(baseline, legacy) {
    const mutations = [];
    const sanitizedBaseline = withHostsSanitizedForSync(baseline);
    const sanitizedLegacy = withHostsSanitizedForSync(legacy);
    for (const collection of CONVERGENT_ENTITY_COLLECTIONS) {
      if (!hasDefinedOwnProperty(legacy, collection)) continue;
      const before = entityMap2(sanitizedBaseline, collection);
      const after = entityMap2(sanitizedLegacy, collection);
      const beforePositions = positionMap(before.keys());
      const afterPositions = positionMap(after.keys());
      const ids = /* @__PURE__ */ new Set([...before.keys(), ...after.keys()]);
      for (const id of [...ids].sort()) {
        const previous = before.get(id);
        const next = after.get(id);
        if (previous && !next) {
          mutations.push({ kind: "entity-delete", collection, entityId: id });
        } else if (next && (!previous || fingerprint3(previous) !== fingerprint3(next) || beforePositions.get(id) !== afterPositions.get(id))) {
          mutations.push({
            kind: "entity-upsert",
            collection,
            entityId: id,
            value: normalizedEntityValue(collection, id, next),
            position: afterPositions.get(id)
          });
        }
      }
    }
    for (const collection of CONVERGENT_STRING_COLLECTIONS) {
      if (!hasDefinedOwnProperty(legacy, collection)) continue;
      const before = stringSet(baseline, collection);
      const after = stringSet(legacy, collection);
      const beforePositions = positionMap(before);
      const afterPositions = positionMap(after);
      for (const value of [...before].sort()) {
        if (!after.has(value)) mutations.push({ kind: "string-entry-delete", collection, value });
      }
      for (const value of [...after].sort()) {
        if (!before.has(value) || beforePositions.get(value) !== afterPositions.get(value)) {
          mutations.push({
            kind: "string-entry-add",
            collection,
            value,
            position: afterPositions.get(value)
          });
        }
      }
    }
    if (hasDefinedOwnProperty(legacy, "settings")) {
      const before = flattenSettings(baseline.settings);
      const after = flattenSettings(legacy.settings);
      const paths = /* @__PURE__ */ new Set([...before.keys(), ...after.keys()]);
      for (const encodedPath of [...paths].sort()) {
        const previous = before.get(encodedPath);
        const next = after.get(encodedPath);
        if (previous && !next) {
          mutations.push({ kind: "setting-delete", path: previous.path });
        } else if (next && (!previous || fingerprint3(previous.value) !== fingerprint3(next.value))) {
          mutations.push({ kind: "setting-set", path: next.path, value: next.value });
        }
      }
    }
    return mutations;
  }
  function applyLegacySyncPayload(state, baseline, legacy, syntheticDeviceId, now) {
    return applyConvergentMutations(
      state,
      syntheticDeviceId,
      diffLegacySyncPayload(baseline, legacy),
      now
    );
  }

  // ../../../root/.cache/netcatty-ios/upstream-v1.2.3/ios-sync-core/entry.ts
  var ENTITY_KEYS = [
    "hosts",
    "keys",
    "identities",
    "proxyProfiles",
    "snippets",
    "notes",
    "groupConfigs",
    "portForwardingRules",
    "knownHosts",
    "monitorPanels"
  ];
  var STRING_KEYS = ["customGroups", "snippetPackages", "noteGroups"];
  function emptyPayload() {
    return { hosts: [], keys: [], identities: [], snippets: [], customGroups: [], syncedAt: 0 };
  }
  function materialize(state, now) {
    return materializeSyncPayloadFromConvergentState(state, { syncedAt: now });
  }
  function additiveLocal(base, local) {
    const out = { ...base };
    const b = base;
    const l = local;
    for (const key of ENTITY_KEYS) {
      const baseList = Array.isArray(b[key]) ? b[key] : [];
      const localList = Array.isArray(l[key]) ? l[key] : [];
      const ids = new Set(baseList.map((item) => item?.id));
      const extra = localList.filter((item) => item?.id && !ids.has(item.id));
      if (extra.length) out[key] = [...baseList, ...extra];
    }
    for (const key of STRING_KEYS) {
      const baseList = Array.isArray(b[key]) ? b[key] : [];
      const localList = Array.isArray(l[key]) ? l[key] : [];
      const extra = localList.filter((item) => !baseList.includes(item));
      if (extra.length) out[key] = [...baseList, ...extra];
    }
    return out;
  }
  function hasEntities(payload) {
    if (!payload) return false;
    const p = payload;
    return [...ENTITY_KEYS, ...STRING_KEYS].some((key) => Array.isArray(p[key]) && p[key].length > 0);
  }
  function syncCycle(inputJson) {
    const input = JSON.parse(inputJson);
    const { deviceId, now } = input;
    const local = input.local ? stripConvergentSyncEnvelope(input.local) : null;
    let remoteState = null;
    if (input.remote) {
      remoteState = validateConvergentSyncPayload(input.remote.meta, input.remote.payload);
      if (!remoteState) return legacyCycle(input, local);
    } else if (!input.replica) {
      return legacyCycle(input, local);
    }
    let canonical;
    if (!input.replica) {
      if (remoteState) {
        const remoteMaterialized = materialize(remoteState, now);
        canonical = hasEntities(local) ? applyLegacySyncPayload(remoteState, remoteMaterialized, additiveLocal(remoteMaterialized, local), deviceId, now) : remoteState;
      } else {
        canonical = createConvergentSyncStateFromPayload(local ?? emptyPayload(), deviceId, now);
      }
    } else {
      const baseline = materialize(input.replica, now);
      const withLocal = local ? applyLegacySyncPayload(input.replica, baseline, local, deviceId, now) : input.replica;
      canonical = remoteState ? mergeConvergentSyncStates(withLocal, remoteState) : withLocal;
    }
    const needsUpload = !remoteState || !versionVectorDominates(remoteState.vector, canonical.vector);
    const remotePayload = input.remote?.payload;
    const upload = needsUpload ? withConvergentSyncEnvelope(canonical, {
      syncedAt: now,
      ...remotePayload?.pluginSidecars ? { pluginSidecars: remotePayload.pluginSidecars } : {},
      ...remotePayload?.aiSessions !== void 0 ? { aiSessions: remotePayload.aiSessions } : {}
    }) : null;
    const output = {
      mode: "v2",
      replica: canonical,
      local: materialize(canonical, now),
      upload,
      conflicts: materializeConvergentSyncState(canonical).conflicts.length
    };
    return JSON.stringify(output);
  }
  function legacyCycle(input, local) {
    const base = input.base ?? null;
    const mine = local ?? emptyPayload();
    let merged;
    let conflicts = 0;
    if (input.remote) {
      const remote = stripConvergentSyncEnvelope(input.remote.payload);
      const localHealed = healPoisonedSecretsForMerge(mine, remote, base);
      const remoteHealed = healPoisonedSecretsForMerge(remote, mine, base);
      const result = mergeSyncPayloads(base, localHealed, remoteHealed);
      conflicts = result.hadConflicts ? 1 : 0;
      merged = withSyncReliabilityMeta(stripSyncPayloadEncryptedCredentials(result.payload), base, {
        deviceId: input.deviceId,
        now: input.now
      });
      const shrink = detectSuspiciousShrink(merged, base, remoteHealed);
      if (shrink.suspicious && !input.overrideShrink) {
        throw new Error('SHRINK_BLOCKED: \u8FD9\u6B21\u540C\u6B65\u4F1A\u5220\u9664\u5F88\u591A\u6761\u76EE\uFF0C\u5DF2\u6682\u505C\u3002\u786E\u8BA4\u6CA1\u95EE\u9898\u7684\u8BDD\u8BF7\u5728\u8BBE\u7F6E\u91CC\u70B9"\u5F3A\u5236\u540C\u6B65"\u3002');
      }
      const upload = cloudSyncPayloadsEqual(merged, remote) ? null : merged;
      const output2 = { mode: "legacy", replica: null, base: upload ?? remote, local: merged, upload, conflicts };
      return JSON.stringify(output2);
    }
    merged = withSyncReliabilityMeta(stripSyncPayloadEncryptedCredentials(mine), base, {
      deviceId: input.deviceId,
      now: input.now
    });
    const output = { mode: "legacy", replica: null, base: merged, local: merged, upload: merged, conflicts };
    return JSON.stringify(output);
  }
  globalThis.NetcattySyncCore = { syncCycle };
})();
