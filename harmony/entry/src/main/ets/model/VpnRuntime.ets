import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { CoreOperationReply, LogRead, ModeLibrary, ProfileSource, VpnStatus, VpnView } from '../vpn/VpnFiles';
import { VpnClient } from '../vpn/VpnClient';

export interface TrafficSample {
  at: number;
  up: number;
  down: number;
}

export interface VpnRuntimeCallbacks {
  onView: (view: VpnView, includeLibrary: boolean) => void;
  onBusy: (action: string) => void;
  onPending: (pending: boolean) => void;
  onSamples: (samples: TrafficSample[]) => void;
  onUnavailable: (profileTitle: string) => void;
}

export function emptyModeLibrary(): ModeLibrary {
  return {
    profiles: [],
    active: '',
    policy: 0,
    mtu: 1400,
    appDefault: 'relay',
    apps: [],
    autoProbe: false,
    updateInterval: 0,
    updateOnStart: false,
    logLevel: 'info',
    dnsMode: 'redir-host',
    dnsServers: [],
    dnsFallback: [],
    fakeIpFilter: [],
    sniffer: false,
    tunStack: 'gvisor'
  };
}

export function emptyVpnStatus(): VpnStatus {
  return {
    id: '',
    phase: 'idle',
    message: '',
    node: '',
    at: 0,
    up: 0,
    down: 0,
    total: 0
  };
}

export function emptyVpnView(): VpnView {
  return {
    profiles: [],
    family: 0,
    policy: 0,
    settings: emptyModeLibrary(),
    delays: {},
    history: [],
    routeCheck: '',
    verification: '',
    status: emptyVpnStatus()
  };
}

export class VpnRuntime {
  private client: VpnClient | undefined = undefined;
  private callbacks: VpnRuntimeCallbacks | undefined = undefined;
  private timer: number = -1;
  private latest: VpnView = emptyVpnView();
  private busy: string = '';
  private pending: boolean = false;
  private samples: TrafficSample[] = [];
  private lastStatusId: string = '';
  private lastSampleAt: number = 0;
  private healthRunning: boolean = false;
  private healthRequested: boolean = false;
  private nextHealthAt: number = 0;
  private healthRoute: string = '';
  private warnedProfile: string = '';
  private nextSubscriptionCheck: number = 0;
  private startupSubscriptionCheck: boolean = true;

  async initialize(context: common.UIAbilityContext): Promise<void> {
    if (this.client === undefined) {
      try {
        this.client = new VpnClient(context);
      } catch {
        hilog.error(0x1111, 'VelaLink', 'Could not create the VPN client');
      }
    }
    try {
      await this.client?.disconnect();
    } catch {
      hilog.warn(0x1111, 'VelaLink', 'Could not clear previous VPN session');
    }
  }

  attach(callbacks: VpnRuntimeCallbacks): void {
    this.callbacks = callbacks;
    this.refresh();
    this.startPolling();
  }

  startPolling(): void {
    if (this.client === undefined || this.timer >= 0) {
      return;
    }
    this.timer = setInterval(() => {
      this.refresh(false);
      if (Date.now() >= this.nextSubscriptionCheck) {
        this.autoRefresh();
      }
      this.checkHealth();
    }, 1000);
    this.autoRefresh();
  }

  pausePolling(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  stop(): void {
    this.pausePolling();
    this.callbacks = undefined;
  }

  async disconnect(): Promise<void> {
    await this.client?.disconnect();
    this.refresh(false);
  }

  async shutdown(): Promise<void> {
    this.stop();
    try {
      await this.client?.disconnect();
    } catch {
      hilog.warn(0x1111, 'VelaLink', 'Could not clear VPN session on exit');
    }
    this.samples = [];
    this.lastStatusId = '';
    this.lastSampleAt = 0;
    this.healthRoute = '';
    this.healthRequested = false;
    this.warnedProfile = '';
    this.nextSubscriptionCheck = 0;
    this.startupSubscriptionCheck = true;
  }

  private refresh(includeLibrary: boolean = true): void {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    let view: VpnView;
    try {
      view = client.view();
    } catch {
      hilog.warn(0x1111, 'VelaLink', 'Could not read the VPN view');
      return;
    }
    if (view.status.phase !== this.latest.status.phase &&
      (view.status.phase === 'idle' || (view.status.phase === 'failed' && !view.status.needsStop))) {
      this.nextSubscriptionCheck = 0;
    }
    this.latest = view;
    const callbacks = this.callbacks;
    if (callbacks !== undefined) {
      callbacks.onView(view, includeLibrary);
    }
    this.sample(view);
  }

  private sample(view: VpnView): void {
    const status = view.status;
    if (status.id !== this.lastStatusId) {
      this.lastStatusId = status.id;
      this.lastSampleAt = 0;
      this.samples = [];
    }
    if (status.phase === 'connected' && status.at !== this.lastSampleAt) {
      this.lastSampleAt = status.at;
      this.samples.push({ at: status.at, up: status.up, down: status.down });
      if (this.samples.length > 24) {
        this.samples.shift();
      }
      const callbacks = this.callbacks;
      if (callbacks !== undefined) {
        callbacks.onSamples(this.samples.slice());
      }
    }
  }

  latestView(): VpnView {
    return this.latest;
  }

  private async checkHealth(): Promise<void> {
    const client = this.client;
    const view = this.latest;
    if (client === undefined || this.healthRunning || this.pending || this.busy.length > 0 ||
      view.profile === undefined || (view.family === 0 && view.policy === 2)) {
      return;
    }
    const now = Date.now();
    const key = view.profile.id + ':' + view.status.id + ':' + view.status.node + ':' +
      view.verification + ':' + (view.settings.nodeStrategy ?? 0);
    if (key !== this.healthRoute) {
      this.healthRoute = key;
      this.nextHealthAt = now + (view.status.verification === 'unverified' ? 1000 : 20000);
    }
    if (now < this.nextHealthAt && !this.healthRequested) {
      return;
    }
    this.healthRequested = false;
    this.healthRunning = true;
    try {
      const result = await client.checkNodeHealth();
      this.nextHealthAt = Date.now() + (result?.nextCheck ?? 15000);
      this.refresh();
      if (result?.reachable && this.warnedProfile === result.profileId) {
        this.warnedProfile = '';
      }
      if (result?.unavailable && this.latest.verification !== 'verified' &&
        this.warnedProfile !== result.profileId && this.timer >= 0) {
        this.warnedProfile = result.profileId;
        this.callbacks?.onUnavailable(result.profileTitle);
      }
    } catch {
      this.nextHealthAt = Date.now() + 15000;
    } finally {
      this.healthRunning = false;
    }
  }

  private async autoRefresh(): Promise<void> {
    const client = this.client;
    if (client === undefined || this.busy.length > 0 || this.pending || this.healthRunning) {
      return;
    }
    const onStart = this.startupSubscriptionCheck;
    this.startupSubscriptionCheck = false;
    this.nextSubscriptionCheck = Date.now() + 60000;
    if (client.canAutoRefresh(onStart)) {
      this.nextSubscriptionCheck = Date.now() + 300000;
      await this.action('autoRefresh', onStart ? 'startup' : '');
    }
  }

  async readProfileSource(id: string): Promise<ProfileSource> {
    const client = this.client;
    if (client === undefined) {
      throw new Error('配置服务尚未就绪');
    }
    return await client.readProfileSource(id);
  }

  async readNodeTypes(id: string): Promise<Record<string, string>> {
    return (await this.client?.readNodeTypes(id)) ?? {};
  }

  async readNodeEndpoints(id: string, names: string[]): Promise<Record<string, string>> {
    return (await this.client?.readNodeEndpoints(id, names)) ?? {};
  }

  async readEndpointCountries(endpoints: string[]): Promise<Record<string, string>> {
    return (await this.client?.readEndpointCountries(endpoints)) ?? {};
  }

  exportProfiles(): string {
    if (this.client === undefined) {
      throw new Error('配置服务尚未就绪');
    }
    return this.client.exportProfiles();
  }

  async readLogs(offset: number): Promise<LogRead> {
    if (this.client === undefined) {
      return { error: '日志服务尚未就绪' };
    }
    try {
      return await this.client.readLogs(offset);
    } catch {
      return { error: '无法读取日志' };
    }
  }

  async clearLogs(): Promise<string> {
    try {
      return await this.client?.clearLogs() ?? '日志服务尚未就绪';
    } catch {
      return '无法清空日志';
    }
  }

  async coreOperation(action: string, value: string = ''): Promise<CoreOperationReply> {
    const client = this.client;
    if (client === undefined) {
      return { error: 'VPN 服务尚未就绪' };
    }
    if (this.busy.length > 0 || this.pending || this.healthRunning) {
      return { error: '当前操作正在处理，请稍后重试' };
    }
    this.setBusy(action);
    try {
      return await client.coreOperation({ action, value });
    } catch {
      return { error: '无法读取内核运行状态，请重试' };
    } finally {
      this.setBusy('');
    }
  }

  async action(action: string, value: string = ''): Promise<string> {
    const client = this.client;
    if (client === undefined) {
      return 'VPN 服务尚未就绪';
    }
    const excluded = action === 'discard' || action === 'routeCheck';
    if ((this.busy.length > 0 || this.pending) && !excluded) {
      return '当前操作正在处理';
    }
    if (!excluded) {
      this.setBusy(action);
    }
    try {
      const error = await client.action(action, value);
      if (action === 'nodeStrategy' && error.length === 0) {
        this.healthRequested = this.latest.status.phase === 'connected';
      }
      if (error.length === 0 && (action === 'updateInterval' || action === 'family')) {
        this.nextSubscriptionCheck = 0;
      }
      this.refresh();
      return error;
    } catch {
      return '无法完成操作，请重试';
    } finally {
      if (!excluded) {
        this.setBusy('');
      }
    }
  }

  async toggle(): Promise<string> {
    const client = this.client;
    if (client === undefined) {
      return 'VPN 服务尚未就绪';
    }
    if (this.pending) {
      return '';
    }
    this.pending = true;
    this.notifyPending(true);
    try {
      const error = await client.action('toggle', '');
      this.refresh();
      return error;
    } catch {
      return '无法完成操作，请重试';
    } finally {
      this.pending = false;
      this.notifyPending(false);
    }
  }

  async importText(value: string): Promise<string> {
    const client = this.client;
    if (client === undefined) {
      return 'VPN 服务尚未就绪';
    }
    if (this.busy.length > 0) {
      return '当前操作正在处理';
    }
    this.setBusy('import');
    try {
      const error = await client.importText(value);
      this.refresh();
      return error;
    } catch {
      return '无法读取配置';
    } finally {
      this.setBusy('');
    }
  }

  async importFile(uri: string, name: string): Promise<string> {
    const client = this.client;
    if (client === undefined) {
      return 'VPN 服务尚未就绪';
    }
    if (this.busy.length > 0) {
      return '当前操作正在处理';
    }
    this.setBusy('import');
    try {
      const error = await client.importFile(uri, name);
      this.refresh();
      return error;
    } catch {
      return '无法读取配置文件';
    } finally {
      this.setBusy('');
    }
  }

  private setBusy(value: string): void {
    this.busy = value;
    const callbacks = this.callbacks;
    if (callbacks !== undefined) {
      callbacks.onBusy(value);
    }
  }

  private notifyPending(value: boolean): void {
    const callbacks = this.callbacks;
    if (callbacks !== undefined) {
      callbacks.onPending(value);
    }
  }
}

export const appVpnRuntime = new VpnRuntime();
