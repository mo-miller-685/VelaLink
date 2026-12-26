import YAML from 'yaml'
import { appPolicy } from './routing'
import type { AppRoute, ClientPreferences, RoutingMode, VelaProfile } from './types'

export const MIXED_PORT = 17890
export const RELAY = 'VelaLink Relay'
export const DEFAULT_MTU = 1500

type Fields = Record<string, unknown>

function fields(value: unknown): Fields {
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error('配置必须包含节点对象。')
  return value as Fields
}

function readString(value: unknown, field: string, fallback = '') {
  if (value === undefined || value === null) return fallback
  if (typeof value !== 'string' || /[\r\n\0]/.test(value)) throw new Error(field + '的格式无效。')
  return value.trim()
}

export function isIpv4Endpoint(host: string) {
  return /^([\d]{1,3}\.){3}[\d]{1,3}$/.test(host) && host.split('.').every((part) => String(Number(part)) === part && Number(part) <= 255)
}

function relayHost(value: unknown, allowIpv4: boolean) {
  const host = readString(value, '服务器').replace(/^\[(.*)\]$/, '$1').toLowerCase()
  if (allowIpv4 && isIpv4Endpoint(host)) return host
  if (host.includes(':')) {
    try {
      const address = new URL('http://[' + host + ']/').hostname.slice(1, -1)
      if (address.startsWith('::ffff:')) throw new Error()
      return address
    } catch {
      throw new Error('中转服务器的 IPv6 地址无效。')
    }
  }
  const domain = /^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?\.?$/i
  if (!domain.test(host) || host.length > 253) throw new Error('中转服务器必须填写 IPv6 地址或有 AAAA 记录的域名。')
  return host.replace(/\.$/, '')
}

function normalize(raw: Fields, source: VelaProfile['source'], clash: boolean): VelaProfile {
  const type = raw.type ?? raw.protocol ?? 'vless'
  if ((type !== 'vless' && type !== 'vmess') || (raw.network && raw.network !== 'tcp')) {
    throw new Error('此版本支持 TCP VLESS/REALITY 和 TCP VMess 节点。')
  }
  const host = relayHost(clash ? raw.server : (raw.host ?? raw.server), source !== 'vela-link')
  const portValue = raw.port ?? 443
  const port = typeof portValue === 'string' && /^\d+$/.test(portValue) ? Number(portValue) : portValue
  const uuid = readString(raw.uuid, 'UUID')
  const sni = readString(raw.sni ?? raw.servername, 'SNI')
  if (typeof port !== 'number' || !Number.isInteger(port) || port < 1 || port > 65535) throw new Error('端口须为 1 至 65535 的整数。')
  if (!/^[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}$/i.test(uuid)) throw new Error('需要有效的节点 UUID。')
  if (raw.udp !== undefined && typeof raw.udp !== 'boolean') throw new Error('UDP 开关须为 true 或 false。')
  if (sni && !/^[a-z\d][a-z\d.-]{0,252}$/i.test(sni)) throw new Error('SNI 地址无效。')
  const common = {
    id: crypto.randomUUID(), name: (readString(raw.name, '名称') || 'VelaLink 节点').slice(0, 160),
    host, port, uuid, sni, udp: raw.udp !== false, source,
  }
  if (type === 'vmess') {
    const alterId = raw.alterId ?? 0
    const cipher = readString(raw.cipher, 'VMess 加密方式', 'auto')
    if (typeof alterId !== 'number' || !Number.isInteger(alterId) || alterId < 0 || alterId > 65535) throw new Error('VMess alterId 无效。')
    if (!['auto', 'aes-128-gcm', 'chacha20-poly1305', 'none', 'zero'].includes(cipher)) throw new Error('该 VMess 加密方式暂不支持。')
    if ([raw.tls, raw['skip-cert-verify']].some((value) => value !== undefined && typeof value !== 'boolean')) throw new Error('VMess TLS 设置无效。')
    return {
      ...common, publicKey: '', shortId: '', flow: '', fingerprint: '', packetEncoding: '',
      vmess: { alterId, cipher, tls: raw.tls === true, skipCertVerify: raw['skip-cert-verify'] === true },
    }
  }
  if (raw.tls === false) throw new Error('VLESS/REALITY 节点需要启用 TLS。')
  const reality = clash ? fields(raw['reality-opts'] ?? {}) : raw
  const publicKey = readString(reality['public-key'] ?? reality.pbk ?? reality.publicKey, 'REALITY 公钥')
  const shortId = readString(reality['short-id'] ?? reality.sid ?? reality.shortId, 'Short ID')
  const flow = readString(raw.flow, '流控', clash ? '' : 'xtls-rprx-vision')
  const fingerprint = readString(raw['client-fingerprint'] ?? raw.fingerprint ?? raw.fp, '客户端指纹', 'chrome')
  const packetEncoding = readString(raw['packet-encoding'], 'UDP 封装', 'xudp')
  if (!sni) throw new Error('需要填写有效的 REALITY SNI。')
  if (!/^[\w-]{43}$/.test(publicKey)) throw new Error('需要有效的 REALITY 公钥。')
  if (!/^(?:[\da-f]{2}){0,8}$/i.test(shortId)) throw new Error('Short ID 须为偶数位十六进制字符串，也可留空。')
  if (flow && flow !== 'xtls-rprx-vision') throw new Error('流控须为空或 xtls-rprx-vision。')
  if (!['', 'packetaddr', 'xudp'].includes(packetEncoding)) throw new Error('UDP 封装须为空、packetaddr 或 xudp。')
  return { ...common, publicKey, shortId, flow, fingerprint, packetEncoding }
}

export function importProfiles(input: string): { profiles: VelaProfile[]; skipped: number } {
  const text = input.trim()
  if (!text) throw new Error('请粘贴配置或选择文件。')
  if (text.length > 2_000_000) throw new Error('配置文件大小超过 2 MB。')
  if (/^(?:<!doctype html|<html|<head|<body)/i.test(text)) throw new Error('收到的是网页，请使用 Clash 订阅配置的下载链接。')
  const link = /^vela:\/\//i.test(text)
  let raw: unknown
  let source: VelaProfile['source'] = link ? 'vela-link' : 'json'
  try {
    if (link) {
      const base64 = text.slice(7).split(/[?#]/)[0].replace(/-/g, '+').replace(/_/g, '/')
      raw = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(Uint8Array.from(atob(base64), (char) => char.charCodeAt(0))))
    } else {
      try { raw = JSON.parse(text) } catch {
        source = 'yaml'
        raw = YAML.parse(text, { maxAliasCount: 0 })
      }
    }
  } catch {
    throw new Error('无法读取配置，请检查 vela://、JSON 或 YAML 格式。')
  }
  const list = Array.isArray(raw) ? raw : fields(raw).proxies
  if (list === undefined) {
    const node = fields(raw)
    if ('proxy-providers' in node) throw new Error('此配置只包含远程代理集。请使用直接返回 proxies 节点列表的订阅链接。')
    return { profiles: [normalize(node, source, 'reality-opts' in node || 'type' in node && 'server' in node && !('pbk' in node || 'publicKey' in node))], skipped: 0 }
  }
  if (!Array.isArray(list) || !list.length) throw new Error('配置中没有可导入的 proxies 节点。')
  const profiles: VelaProfile[] = []
  let firstError: unknown
  for (const node of list) {
    try { profiles.push(normalize(fields(node), source, true)) } catch (error) { firstError ??= error }
  }
  if (!profiles.length) throw new Error('发现 ' + list.length + ' 个节点，其中没有可导入的节点。' + (firstError instanceof Error ? firstError.message : ''))
  return { profiles, skipped: list.length - profiles.length }
}

export function canUseNode(profile: VelaProfile, mode: RoutingMode) {
  return mode === 'proxy' || !isIpv4Endpoint(profile.host)
}

export function mihomoOutbound(profile: VelaProfile, mode: RoutingMode) {
  const ipVersion = mode === 'proxy' ? 'dual' : 'ipv6'
  return profile.vmess ? {
    name: RELAY, type: 'vmess', server: profile.host, port: profile.port, uuid: profile.uuid,
    udp: profile.udp, 'ip-version': ipVersion, alterId: profile.vmess.alterId, cipher: profile.vmess.cipher,
    tls: profile.vmess.tls, ...(profile.sni ? { servername: profile.sni } : {}),
    'skip-cert-verify': profile.vmess.skipCertVerify,
  } : {
    name: RELAY, type: 'vless', server: profile.host, port: profile.port,
    uuid: profile.uuid, flow: profile.flow, tls: true, servername: profile.sni,
    'client-fingerprint': profile.fingerprint, udp: profile.udp, 'ip-version': ipVersion,
    ...(profile.packetEncoding ? { 'packet-encoding': profile.packetEncoding } : {}),
    'reality-opts': { 'public-key': profile.publicKey, 'short-id': profile.shortId },
  }
}

export function buildMihomoConfig(selected: VelaProfile | undefined, prefs: Pick<ClientPreferences, 'apps' | 'appDefault' | 'mode' | 'mtu' | 'routingMode' | 'trafficMode'>) {
  const proxy = prefs.routingMode === 'proxy'
  const trafficMode = proxy ? prefs.trafficMode : 'rule'
  const profile = trafficMode === 'direct' ? undefined : selected
  if (trafficMode !== 'direct' && !profile) throw new Error('请先选择节点。')
  if (profile && !canUseNode(profile, prefs.routingMode)) throw new Error('IPv6 分流需要具有 IPv6 入口的节点。')
  const host = profile?.host ?? ''
  const relayV4 = isIpv4Endpoint(host)
  const relayV6 = host.includes(':')
  const localV4 = ['10.0.0.0/8', '127.0.0.0/8', '169.254.0.0/16', '172.16.0.0/12', '192.168.0.0/16', '224.0.0.0/4', '255.255.255.255/32']
  const localV6 = ['::1/128', 'fc00::/7', 'fe80::/10', 'ff00::/8']
  const relayPrefix = relayV4 ? host + '/32' : relayV6 ? host + '/128' : null
  const ipRule = (prefix: string) => (prefix.includes(':') ? 'IP-CIDR6,' : 'IP-CIDR,') + prefix + ',DIRECT,no-resolve'
  const route = (match: string, policy: AppRoute) => {
    if (policy === 'direct') return [match + ',DIRECT']
    // mihomo skips an outbound without UDP support when handling a UDP packet.
    return profile?.udp ? [match + ',' + RELAY] : [match + ',' + RELAY, match + ',REJECT']
  }
  const fallback = trafficMode === 'rule' ? prefs.appDefault : trafficMode === 'global' ? 'relay' : 'direct'
  const overrides = (trafficMode === 'rule' ? prefs.apps : []).flatMap((app) => {
    const policy = appPolicy(app)
    if (policy === 'default') return []
    if (!app.path || /[,\r\n]/.test(app.path)) throw new Error('应用路径无法用于分流规则。')
    return route('PROCESS-PATH,' + app.path, policy)
  })
  const directDns = ['https://[2606:4700:4700::1111]/dns-query#DIRECT', 'https://223.5.5.5/dns-query#DIRECT']
  const proxyDns = ['https://223.5.5.5/dns-query', 'https://1.1.1.1/dns-query', 'https://[2606:4700:4700::1111]/dns-query']
    .map((url) => url + '#' + encodeURIComponent(RELAY))
  const tun = !proxy || prefs.mode === 'tun'
  const proxyResolvers = proxy && Boolean(profile)
  const namedRelay = host && !relayPrefix ? host : undefined
  return {
    'allow-lan': false,
    mode: 'rule',
    'log-level': 'warning',
    ipv6: true,
    'find-process-mode': 'always',
    tun: tun ? {
      enable: true, device: proxy ? 'VelaLink Proxy' : 'VelaLink IPv4', stack: 'mixed', mtu: prefs.mtu,
      'auto-route': true, 'auto-detect-interface': true, 'strict-route': false,
      'inet6-address': proxy ? ['fdfe:dcba:9876::1/126'] : [],
      'route-address': ['0.0.0.0/1', '128.0.0.0/1', ...(proxy ? ['::/1', '8000::/1'] : [])],
      'route-exclude-address': [...localV4, ...(proxy ? localV6 : []), ...(relayPrefix && (proxy || relayV4) ? [relayPrefix] : [])],
      ...(proxy ? { 'dns-hijack': ['any:53', 'tcp://any:53'] } : { 'dns-mode': 'disabled' }),
    } : { enable: false },
    dns: {
      enable: true, ipv6: true, 'enhanced-mode': proxyResolvers && tun ? 'fake-ip' : 'redir-host',
      ...(proxyResolvers && tun ? {
        'fake-ip-range': '198.18.0.1/16', 'fake-ip-range6': '2001:db8:198:18::1/64',
        'fake-ip-filter': ['localhost', '+.local', '+.lan', ...(namedRelay ? [namedRelay] : [])],
      } : {}),
      ...(proxyResolvers ? { 'nameserver-policy': {
        '+.local': directDns, '+.lan': directDns, ...(namedRelay ? { [namedRelay]: directDns } : {}),
      } } : {}),
      'default-nameserver': ['2606:4700:4700::1111', '223.5.5.5'],
      nameserver: proxyResolvers ? proxyDns : directDns, 'proxy-server-nameserver': directDns, 'direct-nameserver': directDns,
    },
    proxies: profile ? [mihomoOutbound(profile, prefs.routingMode)] : [],
    rules: [
      ...(relayPrefix ? [ipRule(relayPrefix)] : namedRelay ? ['DOMAIN,' + namedRelay + ',DIRECT'] : []),
      'DOMAIN,localhost,DIRECT', 'DOMAIN-SUFFIX,local,DIRECT', 'DOMAIN-SUFFIX,lan,DIRECT',
      ...localV4.map(ipRule),
      ...(proxy ? localV6.map(ipRule) : ['IP-CIDR6,::/0,DIRECT,no-resolve']),
      ...overrides,
      ...route('MATCH', fallback),
    ],
  }
}

