import type { AppRoute, InstalledApp, RoutePolicy, RoutingMode, TrafficMode, TunnelMode } from './types'

export function otherRoutingMode(mode: RoutingMode): RoutingMode {
  return mode === 'proxy' ? 'ipv6-split' : 'proxy'
}

export const routing = {
  'ipv6-split': {
    title: 'IPv6 分流', summary: '原生 IPv6 直连，IPv4 通过自有 IPv6 中转', relay: '参与分流', direct: 'IPv4 直连',
    appHelp: '参与分流的应用通过节点访问 IPv4。所有应用的原生 IPv6 保持直连。',
    lines: 'IPv6 中转线路',
  },
  proxy: {
    title: '代理', summary: 'IPv4 和 IPv6 均按应用规则走节点或直连', relay: '走节点', direct: '直连',
    appHelp: '同一条应用规则同时适用于 IPv4 和 IPv6。',
    lines: '代理线路',
  },
} as const

export const TRAFFIC_MODES: TrafficMode[] = ['rule', 'global', 'direct']
export const trafficLabels: Record<TrafficMode, string> = { rule: '规则', global: '全局', direct: '直连' }

export function trafficScope(mode: TrafficMode) {
  if (mode === 'direct') return '接入的流量直连'
  if (mode === 'rule') return '按应用规则决定流量走向'
  return '公网 IPv4 和 IPv6 都走节点'
}

export function captureLabel(mode: TunnelMode) {
  return mode === 'tun' ? '系统流量（TUN）' : '系统代理'
}

export function captureScope(mode: TunnelMode, routingMode: RoutingMode) {
  if (mode === 'system-proxy') return '仅接入遵循 Windows 系统代理的应用。'
  return routingMode === 'ipv6-split' ? '接入系统 IPv4 TCP / UDP。' : '接入系统 IPv4 和 IPv6 TCP / UDP。'
}

export function appPolicy(app: InstalledApp): RoutePolicy {
  return app.policy ?? 'default'
}

export function appRulesKey(apps: InstalledApp[], mode: RoutingMode, fallback: AppRoute) {
  const overrides = apps.flatMap((app) => {
    const policy = appPolicy(app)
    return policy === 'default' ? [] : [[app.path, policy]]
  })
  return JSON.stringify([mode, fallback, overrides.sort((a, b) => a[0].localeCompare(b[0]))])
}

