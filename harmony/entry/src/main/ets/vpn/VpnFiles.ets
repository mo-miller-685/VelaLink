import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';

export const VPN_NAME = 'VelaVpnAbility';
export const MAX_PROFILE = 2 * 1024 * 1024;
export const MAX_PROFILE_ARCHIVE = 16 * 1024 * 1024;

export interface ProfileArchiveItem {
  family: number;
  title: string;
  content: string;
  overrides?: string;
  subscription?: string;
  selected?: string;
}

export interface ProfileArchive {
  format: string;
  version: number;
  profiles: ProfileArchiveItem[];
}

export interface ProfileSource {
  title: string;
  bytes: ArrayBuffer;
  overrides: string;
  subscription: string;
}

export function profileDocumentName(title: string, suffix: string): string {
  const safe = title.replace(/[\\/:*?"<>|\u0000-\u001f]/g, '_')
    .replace(/\.(?:ya?ml|json|txt)$/i, '').slice(0, 60).trim();
  return (safe || 'VelaLink 配置') + suffix;
}

export function profileDocumentSuffix(text: string): string {
  const content = text.trim();
  if (content.startsWith('{') || content.startsWith('[')) {
    try {
      JSON.parse(content);
      return '.json';
    } catch {
      return '.yaml';
    }
  }
  if (/^[a-z][a-z0-9+.-]*:\/\//i.test(content) || /^[a-z0-9+/=_\s-]+$/i.test(content)) {
    return '.txt';
  }
  return '.yaml';
}

export interface ProxyGroupInfo {
  name: string;
  type: string;
  members: string[];
  selected?: string;
  now?: string;
}

export interface ProviderInfo {
  name: string;
  count: number;
  updatedAt?: number;
}

export interface CoreReply {
  mixedPort?: number;
  error?: string;
  nodes?: string[];
  nodeTypes?: Record<string, string>;
  groups?: ProxyGroupInfo[];
  providers?: ProviderInfo[];
  ruleCount?: number;
  skipped?: number;
  upload?: number;
  download?: number;
  count?: number;
  packetsIn?: number;
  packetsOut?: number;
  verifiedDelay?: number;
  selectedGroup?: string;
  node?: string;
  flows?: FlowInfo[];
  delays?: Record<string, number>;
  up: number;
  down: number;
  total: number;
}

export interface ProfileInfo {
  id: string;
  title: string;
  nodes: string[];
  nodeTypes?: Record<string, string>;
  selected: number;
  source?: string;
  updatedAt?: number;
  skipped?: number;
  used?: number;
  quota?: number;
  expires?: number;
  style?: number;
  groups?: ProxyGroupInfo[];
  groupSelections?: Record<string, string>;
  providers?: ProviderInfo[];
  ruleCount?: number;
}

export interface FlowInfo {
  id: string;
  host: string;
  address: string;
  network: string;
  rule: string;
  chains: string[];
  up: number;
  down: number;
  start: string;
}

export interface ModeLibrary {
  profiles: ProfileInfo[];
  active: string;
  policy: number;
  mtu: number;
  appDefault: string;
  apps: AppRule[];
  autoProbe: boolean;
  nodeStrategy?: number;
  updateInterval?: number;
  lastUpdateInterval?: number;
  updateOnStart?: boolean;
  logLevel?: string;
  dnsMode?: string;
  dnsServers?: string[];
  dnsFallback?: string[];
  dnsPolicies?: Record<string, string>;
  fakeIpFilter?: string[];
  sniffer?: boolean;
  tunStack?: string;
  mixedPort?: number;
  profileNetwork?: boolean;
}

export interface DnsSettings {
  profileNetwork?: boolean;
  mode: string;
  servers: string[];
  fallback: string[];
  fakeIpFilter: string[];
  policies?: Record<string, string>;
  sniffer: boolean;
}

export interface AppRule {
  bundle: string;
  route: string;
}

export interface TrafficBucket {
  at: number;
  up: number;
  down: number;
}

export interface ServiceCommand {
  id: string;
  session: string;
  action: string;
  path: string;
  value: string;
  family: number;
}

export interface GroupSelectionPayload {
  group: string;
  member: string;
}

export interface CommandReply {
  id: string;
  error?: string;
  delays?: Record<string, number>;
  selectedGroup?: string;
  core?: CoreOperationReply;
}

export interface CoreOperation {
  action: string;
  value: string;
}

export interface RuntimeRule {
  index: number;
  type: string;
  payload: string;
  target: string;
  hits: number;
}

export interface RuntimeProvider {
  name: string;
  kind: string;
  source: string;
  count: number;
  behavior?: string;
  updatedAt?: string;
}

export interface DnsAnswer {
  status: string;
  answers: string[];
  authority: string[];
  extra: string[];
}

export interface CoreOperationReply {
  endpoints?: Record<string, string>;
  countries?: Record<string, string>;
  error?: string;
  version?: string;
  rules?: RuntimeRule[];
  total?: number;
  pageSize?: number;
  providers?: RuntimeProvider[];
  groups?: ProxyGroupInfo[];
  dns?: DnsAnswer;
  overrides?: string[];
  groupEdit?: ProfileGroupEdit;
  source?: string;
}

export interface ProfileGroupEdit {
  name: string;
  type: string;
  members?: string[];
  existing: boolean;
  path?: string;
}

export interface NetworkOptions {
  profileNetwork?: boolean;
  dns: string[];
  mtu: number;
  netId: number;
  logLevel?: string;
  dnsMode?: string;
  dnsServers?: string[];
  dnsFallback?: string[];
  dnsPolicies?: Record<string, string>;
  fakeIpFilter?: string[];
  sniffer?: boolean;
  tunStack?: string;
  mixedPort?: number;
  selections?: Record<string, string>;
}

export interface LogRead {
  lines?: string[];
  next?: number;
  size?: number;
  reset?: boolean;
  error?: string;
}

export interface VpnRequest {
  profileNetwork?: boolean;
  configId: string;
  id: string;
  ownerPid?: number;
  node: string;
  mode: number;
  cancelled: boolean;
  mtu?: number;
  allowed?: string[];
  bypass?: string[];
  logLevel?: string;
  dnsMode?: string;
  dnsServers?: string[];
  dnsFallback?: string[];
  dnsPolicies?: Record<string, string>;
  fakeIpFilter?: string[];
  sniffer?: boolean;
  tunStack?: string;
  mixedPort?: number;
  selections?: Record<string, string>;
}

export interface VpnStatus {
  mixedPort?: number;
  id: string;
  phase: string;
  needsStop?: boolean;
  stopFailed?: boolean;
  message: string;
  node: string;
  at: number;
  up: number;
  down: number;
  total: number;
  count?: number;
  packetsIn?: number;
  packetsOut?: number;
  verification?: string;
  verificationMessage?: string;
  flows?: FlowInfo[];
}

export interface VpnView {
  profile?: ProfileInfo;
  profiles: ProfileInfo[];
  candidate?: ProfileInfo;
  family: number;
  policy: number;
  settings: ModeLibrary;
  delays: Record<string, number>;
  history: TrafficBucket[];
  routeCheck: string;
  verification: string;
  status: VpnStatus;
}

export function readText(path: string): string {
  try {
    return fileIo.readTextSync(path);
  } catch {
    return '';
  }
}

export function readRequest(dir: string): VpnRequest | undefined {
  const data = readText(dir + '/request.json');
  try {
    return data ? JSON.parse(data) as VpnRequest : undefined;
  } catch {
    return undefined;
  }
}

export function writeAtomic(path: string, data: string | Uint8Array): void {
  const pending = path + '.' + Math.random().toString(36).substring(2) + '.pending';
  try {
    const file = fileIo.openSync(pending, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
    try {
      const bytes = typeof data === 'string' ? new util.TextEncoder().encodeInto(data) : data;
      const buffer = bytes.byteOffset === 0 && bytes.byteLength === bytes.buffer.byteLength ?
        bytes.buffer : bytes.slice().buffer;
      if (fileIo.writeSync(file.fd, buffer as ArrayBuffer) !== bytes.byteLength) {
        throw new Error('Incomplete write');
      }
    } finally {
      fileIo.closeSync(file);
    }
    fileIo.renameSync(pending, path);
  } catch {
    unlinkIfPresent(pending);
    throw new Error('Could not store VPN data');
  }
}

export function ensureDir(dir: string): void {
  try {
    if (!fileIo.accessSync(dir)) {
      fileIo.mkdirSync(dir, true);
    }
  } catch {
    throw new Error('Could not create the VPN data directory');
  }
}

export function unlinkIfPresent(path: string): void {
  try {
    if (fileIo.accessSync(path)) {
      fileIo.unlinkSync(path);
    }
  } catch {
    // A temporary file in the private directory can be removed on the next update.
  }
}
