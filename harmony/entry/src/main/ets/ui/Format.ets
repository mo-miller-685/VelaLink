import { FlowInfo, ProfileInfo, VpnStatus } from '../vpn/VpnFiles';
import { INK, PHASE_FAILED, PHASE_STARTING, PHASE_STOP_FAILED, PHASE_STOPPING, PHASE_UNVERIFIED, PHASE_VERIFIED,
  PHASE_VERIFYING } from './Theme';

const ACTIVE_PHASES: string[] = ['starting', 'connected', 'stopping'];
const HUES: number[] = [222, 202, 249, 274, 211, 234];

class RgbColor {
  r: number = 0;
  g: number = 0;
  b: number = 0;
}

export function isActive(status: VpnStatus): boolean {
  return ACTIVE_PHASES.includes(status.phase);
}

export function displayPhase(status: VpnStatus, verification: string): string {
  if (status.phase === 'connected') {
    return verification.length > 0 ? verification : 'verifying';
  }
  if (status.phase === 'failed' && status.stopFailed === true) {
    return 'stopFailed';
  }
  return status.phase;
}

export function phaseLabel(status: VpnStatus, verification: string): ResourceStr {
  const phase = displayPhase(status, verification);
  switch (phase) {
    case 'starting':
      return $r('app.string.status_connecting');
    case 'verifying':
      return $r('app.string.status_verifying');
    case 'verified':
      return $r('app.string.status_connected');
    case 'unverified':
      return $r('app.string.status_unverified');
    case 'stopping':
      return $r('app.string.status_stopping');
    case 'stopFailed':
      return $r('app.string.status_stop_failed');
    case 'failed':
      return $r('app.string.status_failed');
    default:
      return $r('app.string.status_idle');
  }
}

export function phaseDescription(phase: string): ResourceStr {
  switch (phase) {
    case 'starting':
      return $r('app.string.status_starting_note');
    case 'verifying':
      return $r('app.string.status_verifying_note');
    case 'unverified':
      return $r('app.string.status_unverified_note');
    case 'stopping':
      return $r('app.string.status_stopping_note');
    default:
      return '';
  }
}

export function phaseColor(phase: string): ResourceColor {
  switch (phase) {
    case 'starting':
      return PHASE_STARTING;
    case 'verifying':
      return PHASE_VERIFYING;
    case 'verified':
      return PHASE_VERIFIED;
    case 'unverified':
      return PHASE_UNVERIFIED;
    case 'stopping':
      return PHASE_STOPPING;
    case 'stopFailed':
      return PHASE_STOP_FAILED;
    case 'failed':
      return PHASE_FAILED;
    default:
      return INK;
  }
}

export function selectedNode(profile: ProfileInfo | undefined): string {
  if (profile === undefined) {
    return '';
  }
  const value = profile.nodes[profile.selected];
  return value !== undefined ? value : '';
}

export function latency(delays: Record<string, number>, id: string, node: string, kind: string = ''): string {
  if (id.length === 0 || node.length === 0) {
    return '—';
  }
  const key = (kind.length > 0 ? kind + ':' : '') + id + ':' + node;
  const value = delays[key];
  if (value === undefined) {
    return '—';
  }
  if (value > 0) {
    return kind === 'entry' ? '可解析' : value + ' ms';
  }
  switch (value) {
    case -1: return '测试超时';
    case -2: return '节点不可加载';
    case -3: return '连接失败';
    case -4: return '响应状态异常';
    default: return '未通过';
  }
}

const BYTE_UNITS: string[] = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];

export interface ByteDisplay {
  amount: string;
  unit: string;
}

export function byteDisplay(bytes: number = 0): ByteDisplay {
  let amount = Number.isFinite(bytes) ? Math.max(0, bytes) : 0;
  let index = 0;
  while (amount >= 999.995 && index < BYTE_UNITS.length - 1) {
    amount /= 1000;
    index++;
  }
  return { amount: amount.toFixed(index === 0 ? 0 : 2), unit: BYTE_UNITS[index] };
}

export function formatBytes(value: number = 0): string {
  const display = byteDisplay(value);
  return display.amount + ' ' + display.unit;
}

function twoDigit(value: number): string {
  return value < 10 ? '0' + value : '' + value;
}

export function formatDate(value: number | undefined): string {
  if (value === undefined || value <= 0) {
    return '—';
  }
  const date = new Date(value);
  return date.getFullYear() + '/' + (date.getMonth() + 1) + '/' + date.getDate() +
    ' ' + date.getHours() + ':' + twoDigit(date.getMinutes());
}

export function formatDay(value: number): string {
  const date = new Date(value);
  return date.getFullYear() + '/' + (date.getMonth() + 1) + '/' + date.getDate();
}

export function formatClock(value: string): string {
  const numeric = Number(value);
  if (!Number.isFinite(numeric) || numeric <= 0) {
    return value;
  }
  const date = new Date(numeric);
  return date.getHours() + ':' + twoDigit(date.getMinutes()) + ':' + twoDigit(date.getSeconds());
}

export function paletteHue(index: number): number {
  return HUES[Math.abs(index) % HUES.length];
}

function hueToRgb(p: number, q: number, t: number): number {
  let value = t;
  if (value < 0) {
    value += 1;
  }
  if (value > 1) {
    value -= 1;
  }
  if (value < 1 / 6) {
    return p + (q - p) * 6 * value;
  }
  if (value < 1 / 2) {
    return q;
  }
  if (value < 2 / 3) {
    return p + (q - p) * (2 / 3 - value) * 6;
  }
  return p;
}

function hslToRgb(hue: number, saturation: number, lightness: number): RgbColor {
  const h = (((hue % 360) + 360) % 360) / 360;
  const s = Math.max(0, Math.min(100, saturation)) / 100;
  const l = Math.max(0, Math.min(100, lightness)) / 100;
  const result = new RgbColor();
  result.r = l;
  result.g = l;
  result.b = l;
  if (s > 0) {
    const q = l < 0.5 ? l * (1 + s) : l + s - l * s;
    const p = 2 * l - q;
    result.r = hueToRgb(p, q, h + 1 / 3);
    result.g = hueToRgb(p, q, h);
    result.b = hueToRgb(p, q, h - 1 / 3);
  }
  return result;
}

export function hslToRgba(hue: number, saturation: number, lightness: number, alpha: number = 1): string {
  const rgb = hslToRgb(hue, saturation, lightness);
  return 'rgba(' + Math.round(rgb.r * 255) + ',' + Math.round(rgb.g * 255) + ',' +
    Math.round(rgb.b * 255) + ',' + alpha + ')';
}

function hexPart(value: number): string {
  const text = Math.round(value * 255).toString(16);
  return text.length === 1 ? '0' + text : text;
}

export function hslToHex(hue: number, saturation: number, lightness: number): string {
  const rgb = hslToRgb(hue, saturation, lightness);
  return '#' + hexPart(rgb.r) + hexPart(rgb.g) + hexPart(rgb.b);
}

export function paletteColor(index: number): string {
  return hslToHex(paletteHue(index), 63, 25);
}

export function profileSeed(profile: ProfileInfo, profiles: ProfileInfo[]): number {
  if (profile.style !== undefined) {
    return Math.abs(profile.style) % 40;
  }
  const index = profiles.findIndex((item: ProfileInfo) => item.id === profile.id);
  return Math.max(0, index) % 40;
}

export function flowRoute(flow: FlowInfo): string {
  const chains = flow.chains ?? [];
  return chains.includes('DIRECT') ? 'direct' : 'relay';
}

export function chainsLabel(flow: FlowInfo, node: string): string {
  return (flow.chains ?? []).join(' → ').replace('VELALINK-SELECTED', node);
}
