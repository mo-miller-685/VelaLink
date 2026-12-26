import { canUseNode, DEFAULT_MTU } from './config'
import { localGroups } from './lines'
import type { ClientPreferences, LegacyPreferences, RoutingMode, StoredPreferences, VelaProfile } from './types'

const modes = ['ipv6-split', 'proxy'] as const

function emptyMode(routingMode: RoutingMode): ClientPreferences {
  return {
    routingMode, profiles: [], groups: [], activeId: null, apps: [], appDefault: 'relay',
    mode: routingMode === 'ipv6-split' ? 'tun' : 'system-proxy', trafficMode: 'rule', autoLatency: true, mtu: DEFAULT_MTU,
  }
}

export const defaultPreferences: StoredPreferences = {
  schemaVersion: 2, activeMode: 'ipv6-split', modes: { 'ipv6-split': emptyMode('ipv6-split'), proxy: emptyMode('proxy') },
}

function normalizeMode(saved: ClientPreferences, routingMode: RoutingMode): ClientPreferences {
  const proxy = routingMode === 'proxy'
  return localGroups({
    ...saved, routingMode, mode: !proxy || saved.mode === 'tun' ? 'tun' : 'system-proxy',
    trafficMode: proxy && (saved.trafficMode === 'direct' || saved.trafficMode === 'global') ? saved.trafficMode : 'rule',
    appDefault: saved.appDefault === 'direct' ? 'direct' : 'relay',
    autoLatency: saved.autoLatency !== false,
  })
}

export function readPreferences(saved: StoredPreferences | LegacyPreferences): StoredPreferences {
  if ('schemaVersion' in saved) {
    return {
      schemaVersion: 2, activeMode: saved.activeMode === 'proxy' ? 'proxy' : 'ipv6-split',
      modes: {
        'ipv6-split': normalizeMode(saved.modes['ipv6-split'], 'ipv6-split'),
        proxy: normalizeMode(saved.modes.proxy, 'proxy'),
      },
    }
  }

  const activeMode = saved.routingMode === 'proxy' ? 'proxy' : 'ipv6-split'
  const result: StoredPreferences = { schemaVersion: 2, activeMode, modes: { 'ipv6-split': emptyMode('ipv6-split'), proxy: emptyMode('proxy') } }
  const legacy = localGroups({ ...saved, appDefault: 'relay' })
  const profiles = new Map(legacy.profiles.map((node) => [node.id, node]))
  const localMode = (node: VelaProfile): RoutingMode => {
    if (!canUseNode(node, 'ipv6-split')) return 'proxy'
    if (node.source === 'vela-link' || (!node.vmess && node.host.includes(':'))) return 'ipv6-split'
    if (saved.modeNodes?.['ipv6-split'] === node.id) return 'ipv6-split'
    if (saved.modeNodes?.proxy === node.id) return 'proxy'
    return activeMode
  }

  for (const group of legacy.groups) {
    const ids: Record<RoutingMode, string[]> = { 'ipv6-split': [], proxy: [] }
    for (const id of group.nodeIds) {
      const profile = profiles.get(id)
      if (!profile) continue
      const mode = group.url ? 'proxy' : localMode(profile)
      ids[mode].push(id)
      result.modes[mode].profiles.push(profile)
    }
    for (const mode of modes) {
      if (ids[mode].length) result.modes[mode].groups.push({ ...group, nodeIds: ids[mode] })
    }
  }

  for (const mode of modes) {
    const settings = result.modes[mode]
    const activeId = [saved.modeNodes?.[mode], saved.activeId].find((id) => settings.profiles.some((node) => node.id === id))
    settings.activeId = activeId ?? settings.profiles[0]?.id ?? null
    settings.apps = (saved.apps ?? []).map(({ policies, policy, ...app }) => ({
      ...app, policy: policies?.[mode] ?? (mode === 'ipv6-split' ? policy : undefined),
    }))
    settings.appDefault = saved.appDefaults?.[mode] === 'direct' ? 'direct' : 'relay'
    settings.autoLatency = saved.autoLatency !== false
    if (mode === activeMode) settings.mtu = saved.mtu ?? DEFAULT_MTU
    if (mode === 'proxy' && activeMode === 'proxy') {
      settings.mode = saved.mode === 'tun' ? 'tun' : 'system-proxy'
      settings.trafficMode = saved.trafficMode === 'direct' || saved.trafficMode === 'global' ? saved.trafficMode : 'rule'
    }
  }
  return result
}

export function withMode(saved: StoredPreferences, settings: ClientPreferences): StoredPreferences {
  return { ...saved, activeMode: settings.routingMode, modes: { ...saved.modes, [settings.routingMode]: settings } }
}
