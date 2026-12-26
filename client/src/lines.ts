import * as desktop from './bridge'
import { canUseNode, importProfiles } from './config'
import type { ClientPreferences, LineDraft, LineGroup, RoutingMode, SubscriptionUsage, VelaProfile } from './types'

export function nodeProtocol(node: VelaProfile) {
  return node.vmess ? 'VMess' : 'VLESS · REALITY'
}

export function endpointAddress(node: VelaProfile) {
  return (node.host.includes(':') ? '[' + node.host + ']' : node.host) + ':' + node.port
}

export function localGroups(saved: ClientPreferences): ClientPreferences {
  const used = new Set<string>()
  const ids = new Set(saved.profiles.map((node) => node.id))
  const groups = (saved.groups ?? []).map((group) => ({
    ...group, nodeIds: group.nodeIds.filter((id) => {
      if (!ids.has(id) || used.has(id)) return false
      used.add(id)
      return true
    }),
  })).filter((group) => group.nodeIds.length)
  const remaining = saved.profiles.filter((node) => !used.has(node.id))
  if (remaining.length) {
    groups.unshift({
      id: crypto.randomUUID(), name: remaining.length === 1 ? remaining[0].name : '本地节点',
      nodeIds: remaining.map((node) => node.id),
    })
  }
  const activeId = saved.activeId === null || ids.has(saved.activeId) ? saved.activeId : saved.profiles[0]?.id ?? null
  return { ...saved, groups, activeId }
}

function titleFromHeader(value: string | null) {
  if (!value) return ''
  try {
    const decoded = /^base64:/i.test(value)
      ? new TextDecoder('utf-8', { fatal: true }).decode(Uint8Array.from(atob(value.slice(7).replace(/-/g, '+').replace(/_/g, '/')), (char) => char.charCodeAt(0)))
      : value
    return decoded.replace(/[\u0000-\u001f\u007f]/g, '').trim().slice(0, 80)
  } catch {
    return ''
  }
}

function parseUsage(header: string | null): SubscriptionUsage | undefined {
  if (!header) return undefined
  const fields = new Map(header.split(';').map((entry) => {
    const [key, value] = entry.trim().split('=', 2)
    return [key?.toLowerCase(), value] as const
  }))
  const integer = (key: string) => {
    const value = fields.get(key)
    const parsed = value && /^\d+$/.test(value) ? Number(value) : NaN
    return Number.isSafeInteger(parsed) ? parsed : undefined
  }
  const upload = integer('upload')
  const download = integer('download')
  const total = integer('total')
  if (upload === undefined || download === undefined || total === undefined || !Number.isSafeInteger(upload + download)) return undefined
  const expires = integer('expire')
  const expiresAt = expires && expires < 8_640_000_000_000 ? expires * 1000 : undefined
  return { used: upload + download, total, expiresAt }
}

export async function prepareLine(text: string, mode: RoutingMode): Promise<LineDraft> {
  let config = text.trim()
  let url: string | undefined
  let title = ''
  let usage: SubscriptionUsage | undefined
  if (/^https?:\/\//i.test(config)) {
    if (mode === 'ipv6-split') throw new Error('订阅链接请导入代理线路。IPv6 分流请导入自有 IPv6 节点的配置。')
    if (!desktop.isDesktop) throw new Error('请在 Windows 客户端中下载订阅。')
    if (/\s/.test(config)) throw new Error('请粘贴一条完整的订阅链接。')
    const address = new URL(config)
    address.hash = ''
    url = address.href
    const downloaded = await desktop.fetchSubscription(url)
    config = downloaded.content
    title = titleFromHeader(downloaded.title) || address.hostname
    usage = parseUsage(downloaded.usage)
  }
  const { profiles, skipped } = importProfiles(config)
  const nodes = profiles.filter((node) => canUseNode(node, mode))
  if (!nodes.length) throw new Error('这份配置只有 IPv4 入口。请导入代理线路。')
  return {
    name: title || (nodes.length === 1 ? nodes[0].name : '本地配置'),
    nodes, skipped: skipped + profiles.length - nodes.length, url, usage,
  }
}

export function mergeLine(prefs: ClientPreferences, draft: LineDraft, previous?: LineGroup) {
  const previousIds = new Set(previous?.nodeIds ?? [])
  const present = new Map<string, string[]>()
  const identity = (node: VelaProfile) => JSON.stringify([node.name, node.host, node.port, Boolean(node.vmess)])
  prefs.profiles.filter((node) => previousIds.has(node.id)).forEach((node) => {
    const key = identity(node)
    const entries = present.get(key) ?? []
    entries.push(node.id)
    present.set(key, entries)
  })
  const nodes = draft.nodes.map((node) => ({ ...node, id: present.get(identity(node))?.shift() ?? node.id }))
  const group: LineGroup = {
    id: previous?.id ?? crypto.randomUUID(),
    name: draft.name.trim().slice(0, 80) || previous?.name || '新配置',
    nodeIds: nodes.map((node) => node.id), url: draft.url, usage: draft.usage,
    skipped: draft.skipped, updatedAt: Date.now(),
  }
  const profiles = [...prefs.profiles.filter((node) => !previousIds.has(node.id)), ...nodes]
  const groups = previous ? prefs.groups.map((item) => item.id === previous.id ? group : item) : [...prefs.groups, group]
  const kept = profiles.some((node) => node.id === prefs.activeId)
  const compatible = (node: VelaProfile) => canUseNode(node, prefs.routingMode)
  const activeId = kept ? prefs.activeId
    : nodes.find(compatible)?.id
    ?? profiles.find(compatible)?.id
    ?? null
  return { preferences: { ...prefs, profiles, groups, activeId }, group }
}

export function dropLine(prefs: ClientPreferences, group: LineGroup): ClientPreferences {
  const removed = new Set(group.nodeIds)
  const profiles = prefs.profiles.filter((node) => !removed.has(node.id))
  const activeId = prefs.activeId && removed.has(prefs.activeId)
    ? profiles.find((node) => canUseNode(node, prefs.routingMode))?.id ?? null
    : prefs.activeId
  return { ...prefs, profiles, activeId, groups: prefs.groups.filter((item) => item.id !== group.id) }
}

