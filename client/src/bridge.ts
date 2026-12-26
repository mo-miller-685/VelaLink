import { invoke } from '@tauri-apps/api/core'
import type { ClientPreferences, ConnectionSnapshot, CoreStatus, InstalledApp, LegacyPreferences, RoutingMode, StoredPreferences, SubscriptionDownload, TrafficHistory } from './types'

export const isDesktop = Boolean((window as Window & { __TAURI_INTERNALS__?: unknown }).__TAURI_INTERNALS__)

export const coreStatus = () => invoke<CoreStatus>('core_status')
type CoreRequest = { config: object; mode: ClientPreferences['mode']; routingMode: RoutingMode; appRulesKey?: string }
export const startCore = (request: CoreRequest) => invoke<CoreStatus>('start_core', { request })
export const switchCore = (request: CoreRequest, preferences: StoredPreferences) => invoke<CoreStatus>('switch_core', { request, preferences })
export const stopCore = () => invoke<CoreStatus>('stop_core')
export const connections = () => invoke<ConnectionSnapshot | null>('connections')
export const trafficHistory = () => invoke<TrafficHistory>('traffic_history')
export const probeRelay = (ipv6 = false) => invoke<number>('probe_relay', { ipv6 })
export const probeNativeIpv6 = () => invoke<number>('probe_native_ipv6')
export const testNodeDelays = (outbounds: object[], routingMode: RoutingMode) => invoke<Array<number | null>>('test_node_delays', { outbounds, routingMode })
export const closeConnection = (id: string) => invoke<void>('close_connection', { id })
export const fetchSubscription = (url: string) => invoke<SubscriptionDownload>('fetch_subscription', { url })
export const checkLineIpv6 = (host: string) => invoke<boolean | null>('check_line_ipv6', { host })
export const detectApps = () => invoke<InstalledApp[]>('detect_apps')
export const loadPreferences = () => invoke<StoredPreferences | LegacyPreferences | null>('load_preferences')
export const savePreferences = (preferences: StoredPreferences) => invoke<void>('save_preferences', { preferences })
export const relaunchElevated = () => invoke<void>('relaunch_elevated')

