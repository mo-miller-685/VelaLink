export type Page = 'overview' | 'profiles' | 'apps' | 'connections' | 'settings'
export type RoutingMode = 'ipv6-split' | 'proxy'
export type TrafficMode = 'rule' | 'global' | 'direct'
export type AppRoute = 'relay' | 'direct'
export type RoutePolicy = 'default' | AppRoute
export type TunnelMode = 'system-proxy' | 'tun'

export interface VelaProfile {
  id: string
  name: string
  host: string
  port: number
  uuid: string
  sni: string
  publicKey: string
  shortId: string
  flow: string
  fingerprint: string
  packetEncoding: string
  udp: boolean
  source: 'vela-link' | 'yaml' | 'json'
  vmess?: {
    cipher: string
    alterId: number
    tls: boolean
    skipCertVerify: boolean
  }
}

export interface SubscriptionUsage {
  used: number
  total: number
  expiresAt?: number
}

export interface LineGroup {
  id: string
  name: string
  nodeIds: string[]
  url?: string
  updatedAt?: number
  skipped?: number
  usage?: SubscriptionUsage
}

export interface LineDraft {
  name: string
  nodes: VelaProfile[]
  skipped: number
  url?: string
  usage?: SubscriptionUsage
}

export interface SubscriptionDownload {
  content: string
  title: string | null
  usage: string | null
}

export interface InstalledApp {
  id: string
  name: string
  processName: string
  path: string
  policy?: RoutePolicy
}

export interface ClientPreferences {
  profiles: VelaProfile[]
  groups: LineGroup[]
  activeId: string | null
  apps: InstalledApp[]
  mode: TunnelMode
  routingMode: RoutingMode
  trafficMode: TrafficMode
  autoLatency: boolean
  appDefault: AppRoute
  mtu: number
}

export interface StoredPreferences {
  schemaVersion: 2
  activeMode: RoutingMode
  modes: Record<RoutingMode, ClientPreferences>
}

export interface LegacyPreferences extends Omit<ClientPreferences, 'appDefault' | 'apps'> {
  apps: Array<InstalledApp & { policies?: Partial<Record<RoutingMode, AppRoute>> }>
  appDefaults?: Partial<Record<RoutingMode, AppRoute>>
  modeNodes?: Partial<Record<RoutingMode, string | null>>
}

export interface CoreStatus {
  running: boolean
  version: string
  elevated: boolean
  mode?: TunnelMode
  routingMode?: RoutingMode
  appRulesKey?: string
  error?: string
}

export interface CoreConnection {
  id: string
  metadata: {
    process: string
    processPath: string
    host: string
    destinationIP: string
    destinationPort: string
    network: string
    remoteDestination: string
  }
  chains: string[]
  rule: string
  rulePayload: string
  upload: number
  download: number
  start: string
}

export interface ConnectionSnapshot {
  uploadTotal: number
  downloadTotal: number
  connections: CoreConnection[] | null
  speed: Transfer | null
}

export interface Transfer {
  down: number
  up: number
}

export interface TrafficHistory {
  buckets: Array<[number, Transfer]>
  warning: string | null
}

