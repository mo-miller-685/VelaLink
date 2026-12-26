import { common, Want } from '@kit.AbilityKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { process, url, util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { http, vpnExtension } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { allNodesUnavailable, chooseNode, NODE_AUTO, NODE_FALLBACK, NODE_MANUAL, rankedNodes } from '../model/NodeSelection';
import { GroupSelectCommand } from '../model/SheetModels';
import { domainPattern } from '../model/DomainRules';
import { formatBytes } from '../ui/Format';
import { prepareGeoIp } from './GeoIpAssets';
import { AppRule, CommandReply, CoreOperation, CoreOperationReply, CoreReply, DnsSettings, ensureDir,
  GroupSelectionPayload, LogRead, MAX_PROFILE,
  MAX_PROFILE_ARCHIVE, ModeLibrary, ProfileArchive, ProfileGroupEdit, ProfileInfo, ProfileSource, ProxyGroupInfo,
  readRequest, readText, ServiceCommand, TrafficBucket,
  unlinkIfPresent, VPN_NAME,
  VpnRequest, VpnStatus, VpnView, writeAtomic } from './VpnFiles';

interface Library {
  family: number;
  modes: ModeLibrary[];
}

interface SavedProfile {
  info: ProfileInfo;
  url?: string;
}

interface Download {
  content: string;
  title: string;
  usage: string;
}

interface ProfileCommand {
  id: string;
  index?: number;
  text?: string;
}

interface OverrideValidation {
  path: string;
  text: string;
}

interface NodeEndpointQuery {
  path: string;
  names: string[];
}

interface EndpointCountryQuery {
  database: string;
  endpoints: string[];
}

interface AppSettings {
  fallback: string;
  apps: AppRule[];
}

interface NativeInspector {
  inspectAsync(path: string, family: number): Promise<string>;
  coreOperation(action: string, value: string): Promise<string>;
  probe(path: string, query: string, family: number): Promise<string>;
  logs(home: string, offset: string): string;
  clearLogs(home: string): string;
}

interface NativeModule {
  default: NativeInspector;
}

export interface NodeHealthUpdate {
  profileId: string;
  profileTitle: string;
  unavailable: boolean;
  reachable: boolean;
  nextCheck: number;
}

const PROBE_BATCH_SIZE = 24;
const HEALTH_BATCH_SIZE = 6;

export class VpnClient {
  private library: Library;
  private candidate?: SavedProfile;
  private delays: Record<string, number> = {};
  private routeCheck = '';
  private historyText = '';
  private history: TrafficBucket[] = [];
  private statusText = '';
  private publishedStatus?: VpnStatus;
  private authorization?: vpnExtension.VpnObserver;
  private authorizationPending: VpnStatus | undefined = undefined;
  private readonly authorizationObservers: vpnExtension.VpnObserver[] = [];
  private current?: VpnStatus;
  private stopping?: Promise<string>;
  private busy = false;
  private commandInFlight = false;
  private startGeneration: number = 0;
  private healthKey: string = '';
  private healthIndex: number = 0;
  private healthDelays: Record<string, number> = {};
  private readonly dir: string;
  private readonly context: common.UIAbilityContext;
  private readonly want: Want;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
    this.dir = context.filesDir + '/velavpn';
    ensureDir(this.dir);
    this.want = { bundleName: context.abilityInfo.bundleName, abilityName: VPN_NAME };
    this.library = { family: 0, modes: [this.emptyMode(), this.emptyMode()] };
    const saved = readText(this.dir + '/library.json');
    try {
      if (saved) {
        this.library = JSON.parse(saved) as Library;
      } else {
        const existing = readText(this.dir + '/profile.json');
        if (existing) {
          const profile = JSON.parse(existing) as ProfileInfo;
          profile.source = '文件';
          this.mode.profiles.push(profile);
          this.mode.active = profile.id;
          this.save();
        }
      }
    } catch {
      this.library = { family: 0, modes: [this.emptyMode(), this.emptyMode()] };
    }
  }

  private emptyMode(): ModeLibrary {
    return { profiles: [], active: '', policy: 0, mtu: 1400, appDefault: 'relay', apps: [], autoProbe: false,
      updateInterval: 0, updateOnStart: false, logLevel: 'info', dnsMode: 'redir-host', dnsServers: [],
      dnsFallback: [], fakeIpFilter: [], sniffer: false, tunStack: 'gvisor' };
  }

  private get mode(): ModeLibrary {
    return this.library.modes[this.library.family];
  }

  private get profile(): ProfileInfo | undefined {
    return this.mode.profiles.find((item: ProfileInfo) => item.id === this.mode.active);
  }

  private save(): void {
    writeAtomic(this.dir + '/library.json', JSON.stringify(this.library));
  }

  private path(id: string): string {
    return this.dir + '/profile-' + id + '.yaml';
  }

  async readProfileSource(id: string): Promise<ProfileSource> {
    const profile = this.mode.profiles.find((item: ProfileInfo) => item.id === id);
    if (profile === undefined || !/^[a-z0-9_-]+$/i.test(id)) {
      throw new Error('找不到该配置');
    }
    const file = await fileIo.open(this.path(id), fileIo.OpenMode.READ_ONLY);
    try {
      const size = (await fileIo.stat(file.fd)).size;
      if (size <= 0 || size > MAX_PROFILE) {
        throw new Error('配置文件内容为空或超过 2 MiB');
      }
      const bytes = new ArrayBuffer(size);
      let offset = await fileIo.read(file.fd, bytes);
      const data = new Uint8Array(bytes);
      while (offset < size) {
        const remainder = new ArrayBuffer(size - offset);
        const count = await fileIo.read(file.fd, remainder, { offset });
        if (count <= 0) {
          throw new Error('配置文件读取不完整');
        }
        data.set(new Uint8Array(remainder, 0, count), offset);
        offset += count;
      }
      return { title: profile.title, bytes, overrides: readText(this.path(id) + '.rules'),
        subscription: readText(this.dir + '/source-' + id) };
    } finally {
      await fileIo.close(file);
    }
  }

  private removeProfileFile(id: string): void {
    unlinkIfPresent(this.path(id));
    unlinkIfPresent(this.path(id) + '.rules');
    if (!/^[a-z0-9]+$/.test(id)) {
      return;
    }
    try {
      const cache = this.dir + '/core/provider-cache/profile-' + id + '.yaml';
      if (fileIo.accessSync(cache)) {
        fileIo.rmdirSync(cache);
      }
    } catch {
      hilog.warn(0x1111, 'VelaVpn', 'Could not remove expired provider cache');
    }
  }

  view(): VpnView {
    const status = this.state();
    const raw = readText(this.dir + '/traffic-' + this.library.family + '.json');
    if (raw !== this.historyText) {
      this.historyText = raw;
      try {
        this.history = raw ? JSON.parse(raw) as TrafficBucket[] : [];
      } catch {
        this.history = [];
      }
    }
    return { profile: this.profile, profiles: this.mode.profiles, candidate: this.candidate?.info,
      family: this.library.family, policy: this.mode.policy, settings: this.mode, delays: this.delays,
      history: this.history, routeCheck: this.routeCheck, verification: status.verification ?? '', status };
  }

  private state(): VpnStatus {
    const request = readRequest(this.dir);
    const fallback: VpnStatus = {
      id: '', phase: 'idle', message: '', node: '', at: 0, up: 0, down: 0, total: 0
    };
    const data = readText(this.dir + '/status.json');
    if (data !== this.statusText) {
      this.statusText = data;
      try {
        this.publishedStatus = data ? JSON.parse(data) as VpnStatus : undefined;
      } catch {
        this.publishedStatus = undefined;
      }
    }
    let status = this.publishedStatus;
    if (!request || request.id !== status?.id) {
      status = this.current ?? fallback;
    } else if (this.current?.id === status.id && this.current.phase === 'stopping' &&
      (status.phase === 'connected' || status.phase === 'starting')) {
      status = this.current;
    }
    const age = Date.now() - status.at;
    if ((status.phase === 'starting' && age > 60000) ||
      ((status.phase === 'connected' || status.phase === 'stopping') && age > 10000)) {
      return {
        id: status.id, phase: 'failed', needsStop: true, stopFailed: status.phase === 'stopping',
        message: status.phase === 'stopping' ? '系统未确认 VPN 已停止，请重试' : 'VPN 服务长时间未响应，请先停止后重试',
        node: status.node, at: status.at, up: 0, down: 0, total: status.total
      };
    }
    return status;
  }

  async importFile(uri: string, title: string): Promise<string> {
    if (this.busy) {
      return '当前操作正在处理';
    }
    this.busy = true;
    try {
      const file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      let data: ArrayBuffer;
      let count = 0;
      try {
        const size = fileIo.statSync(file.fd).size;
        if (size < 1 || size > MAX_PROFILE) {
          return '请选择 2 MiB 以内的配置文件';
        }
        data = new ArrayBuffer(size);
        while (count < size) {
          const chunk = new ArrayBuffer(size - count);
          const read = fileIo.readSync(file.fd, chunk);
          if (read === 0) {
            return '配置文件读取不完整';
          }
          new Uint8Array(data).set(new Uint8Array(chunk, 0, read), count);
          count += read;
        }
      } finally {
        fileIo.closeSync(file);
      }
      const decoder = util.TextDecoder.create('utf-8', { fatal: true });
      return await this.prepare(title.replace(/\.(ya?ml|json|txt)$/i, ''), decoder.decodeToString(new Uint8Array(data)), '文件');
    } catch {
      return '无法读取配置文件';
    } finally {
      this.busy = false;
    }
  }

  async importText(value: string): Promise<string> {
    if (this.busy) {
      return '当前操作正在处理';
    }
    this.busy = true;
    try {
      const text = value.trim();
      if (!/^https?:\/\//i.test(text)) {
        return await this.prepare('本地配置', text, '文本');
      }
      const downloaded = await this.download(text);
      return await this.prepare(downloaded.title, downloaded.content, '订阅', text, downloaded.usage);
    } catch (error) {
      return (error as Error).message || '无法导入配置';
    } finally {
      this.busy = false;
    }
  }

  private async download(address: string): Promise<Download> {
    const allow = (target: string, requireHttps: boolean): boolean => {
      try {
        const parsed = url.URL.parseURL(target);
        return target.length <= 8192 && !!parsed.hostname && !parsed.username && !parsed.password &&
          (parsed.protocol === 'https:' || (!requireHttps && parsed.protocol === 'http:'));
      } catch {
        return false;
      }
    };
    if (!allow(address, false)) {
      throw new Error('请输入有效的 HTTP 或 HTTPS 订阅链接');
    }
    let request: http.HttpRequest | undefined;
    const headers: Record<string, string> = { 'User-Agent': 'mihomo/1.19.34',
      'Accept': 'text/yaml, application/yaml, application/json, text/plain, */*' };
    let requireHttps = /^https:/i.test(address);
    try {
      request = http.createHttp();
      const chain = new http.HttpInterceptorChain();
      const redirect: http.HttpInterceptor = {
        interceptorType: http.InterceptorType.NETWORK_CONNECT,
        interceptorHandle: async (context: http.HttpRequestContext): Promise<boolean> => {
          if (!allow(context.url, requireHttps)) {
            return false;
          }
          requireHttps = requireHttps || /^https:/i.test(context.url);
          return true;
        }
      };
      let response: http.HttpResponse;
      try {
        if (!chain.addChain([redirect]) || !chain.apply(request)) {
          throw new Error('HTTP interceptor unavailable');
        }
        response = await request.request(address.split('#')[0], {
          method: http.RequestMethod.GET, expectDataType: http.HttpDataType.STRING, maxRedirects: 5,
          connectTimeout: 10000, readTimeout: 15000, maxLimit: MAX_PROFILE, usingCache: false, header: headers
        });
      } catch {
        throw new Error('下载订阅失败，请检查链接和网络');
      }
      if (response.responseCode !== 200 || typeof response.result !== 'string') {
        throw new Error('订阅服务器未返回可用配置（HTTP ' + response.responseCode + '）');
      }
      const metadata = response.header as Record<string, string>;
      let title = '订阅配置';
      let usage = '';
      for (const key of Object.keys(metadata)) {
        if (key.toLowerCase() === 'profile-title') {
          const value = String(metadata[key]).trim();
          if (value && !value.startsWith('base64:') && !/https?:\/\//i.test(value)) {
            title = value.slice(0, 100);
          }
        }
        if (key.toLowerCase() === 'subscription-userinfo') {
          usage = String(metadata[key]).slice(0, 1024);
        }
      }
      return { title, usage, content: response.result };
    } finally {
      request?.destroy();
    }
  }

  private async select(command: ProfileCommand): Promise<string> {
    const profile = this.mode.profiles.find((item: ProfileInfo) => item.id === command.id);
    const index = command.index ?? profile?.selected ?? -1;
    if (!profile || !Number.isInteger(index) || !profile.nodes[index]) {
      return '找不到所选节点';
    }
    const state = this.state();
    const previousProfile = this.profile;
    if (previousProfile?.id === profile.id && previousProfile.selected === index && state.phase !== 'connected') {
      return '';
    }
    const previousIndex = profile.selected;
    const previousActive = this.mode.active;
    const live = state.phase === 'connected' && this.mode.policy !== 2;
    if (live) {
      const result = await this.command('switch', this.path(profile.id), profile.nodes[index]);
      if (result.error) {
        return result.error;
      }
      if (result.selectedGroup) {
        const group = profile.groups?.find((item: ProxyGroupInfo) => item.name === result.selectedGroup);
        if (group !== undefined) {
          this.storeGroupSelection(profile, group, profile.nodes[index]);
        }
      }
    } else if (!this.canEditTunnel() && state.phase !== 'connected') {
      return '当前 VPN 正在切换状态，请稍后再试';
    }
    profile.selected = index;
    this.mode.active = profile.id;
    try {
      this.save();
    } catch (error) {
      profile.selected = previousIndex;
      this.mode.active = previousActive;
      if (live && previousProfile) {
        await this.command('switch', this.path(previousProfile.id), previousProfile.nodes[previousProfile.selected]);
      }
      throw error as Error;
    }
    return '';
  }

  private async selectGroup(command: GroupSelectCommand): Promise<string> {
    const profile = this.mode.profiles.find((item: ProfileInfo) => item.id === command.id);
    if (profile === undefined) {
      return '找不到要切换的配置';
    }
    const group = (profile.groups ?? []).find((item: ProxyGroupInfo) => item.name === command.group);
    if (this.library.family === 1) {
      return '当前代理组不支持手动选择成员';
    }
    const state = this.state();
    if (state.phase === 'connected' && this.mode.policy !== 2 && this.mode.active === profile.id) {
      const payload: GroupSelectionPayload = { group: command.group, member: command.member };
      const result = await this.command('selectGroup', this.path(profile.id), JSON.stringify(payload));
      if (result.error) {
        return result.error;
      }
    } else if (state.phase !== 'connected' && !this.canEditTunnel()) {
      return '当前 VPN 正在切换状态，请稍后再试';
    } else if (group === undefined || !group.members.includes(command.member) ||
      !['select', 'url-test', 'fallback'].includes(group.type)) {
      return '找不到可手动选择的代理组成员';
    }
    if (group !== undefined) {
      if (!group.members.includes(command.member)) {
        group.members = group.members.concat(command.member);
      }
      this.storeGroupSelection(profile, group, command.member);
      this.save();
    }
    return '';
  }

  private storeGroupSelection(profile: ProfileInfo, group: ProxyGroupInfo, member: string): void {
    const selections = this.explicitGroupSelections(profile);
    selections[group.name] = member;
    profile.groupSelections = selections;
    group.selected = member;
  }

  private explicitGroupSelections(profile: ProfileInfo): Record<string, string> {
    const selections: Record<string, string> = {};
    const current = profile.groupSelections ?? {};
    for (const group of profile.groups ?? []) {
      const member = current[group.name];
      // Older imports put the first member of every group into this map without marking a user selection.
      if (member !== undefined && group.members.includes(member) &&
        ['select', 'url-test', 'fallback'].includes(group.type) &&
        (group.selected === member || member !== group.members[0])) {
        selections[group.name] = member;
      }
    }
    return selections;
  }

  async toggle(): Promise<string> {
    if (this.busy) {
      return '当前操作正在处理';
    }
    const state = this.state();
    if (state.phase === 'starting' || state.phase === 'connected' ||
      (state.phase === 'failed' && state.needsStop)) {
      return await this.stop(state);
    }
    if (state.phase === 'stopping') {
      return '';
    }
    const profile = this.profile;
    const mode = this.library.family === 1 ? 3 : this.mode.policy;
    if (mode !== 2 && (!profile || !profile.nodes[profile.selected])) {
      return '请先导入配置并选择节点';
    }
    const allowed: string[] | undefined = (mode === 0 || mode === 3) && this.mode.appDefault === 'direct' ?
      this.mode.apps.filter((rule: AppRule) => rule.route === 'relay').map((rule: AppRule) => rule.bundle) : undefined;
    const bypass: string[] | undefined = (mode === 0 || mode === 3) && !allowed ?
      this.mode.apps.filter((rule: AppRule) => rule.route === 'direct').map((rule: AppRule) => rule.bundle) : undefined;
    if (allowed?.length === 0) {
      return '请至少添加一个使用节点的应用，或调整默认策略';
    }

    const generation = ++this.startGeneration;
    let node = '直接连接';
    const grouped = mode < 2 && profile !== undefined && (profile.groups?.length ?? 0) > 0;
    if (mode !== 2 && profile !== undefined) {
      if (grouped) {
        node = profile.nodes[profile.selected] ?? profile.nodes[0] ?? '';
        if (node.length === 0) {
          return '请先导入配置并选择节点';
        }
      } else {
        this.busy = true;
        try {
          node = await this.pickStartNode(profile, generation);
        } finally {
          this.busy = false;
        }
        if (generation !== this.startGeneration) {
          return '';
        }
        if (node.length === 0) {
          return '请先选择要连接的节点。';
        }
      }
    }
    const id = Date.now().toString(36) + Math.random().toString(36).substring(2);
    const request: VpnRequest = { id, node, mode, cancelled: false, configId: profile?.id ?? '', ownerPid: process.pid,
      mtu: this.mode.mtu, allowed, bypass, selections: profile ? this.explicitGroupSelections(profile) : undefined,
      logLevel: this.mode.logLevel ?? 'info', dnsMode: this.mode.dnsMode ?? 'redir-host',
      dnsServers: this.mode.dnsServers ?? [], dnsFallback: this.mode.dnsFallback ?? [],
      dnsPolicies: this.mode.dnsPolicies,
      profileNetwork: this.mode.profileNetwork,
      fakeIpFilter: this.mode.fakeIpFilter ?? [], sniffer: this.mode.sniffer ?? false,
      tunStack: this.mode.tunStack ?? 'gvisor', mixedPort: this.mode.mixedPort };
    const pending: VpnStatus = { id, phase: 'starting', message: '', node, at: Date.now(), up: 0, down: 0, total: 0 };
    this.routeCheck = '';
    try {
      writeAtomic(this.dir + '/request.json', JSON.stringify(request));
      writeAtomic(this.dir + '/status.json', JSON.stringify(pending));
      this.current = pending;
      this.observeAuthorization(pending);
      const want: Want = { bundleName: this.want.bundleName, abilityName: VPN_NAME, parameters: { sessionId: id } };
      await vpnExtension.startVpnExtensionAbility(want);
      hilog.info(0x1111, 'VelaVpn', 'Start request accepted by system');
      return '';
    } catch (error) {
      this.clearAuthorization();
      const code = (error as BusinessError).code;
      hilog.warn(0x1111, 'VelaVpn', 'Start request rejected (%{public}d)', code ?? 0);
      const stored = readRequest(this.dir);
      if (stored?.id === id && !stored.cancelled) {
        this.current = this.transition(pending, 'failed',
          code ? '系统拒绝启动 VPN（' + code + '）' : 'VPN 启动失败，请检查系统授权');
        writeAtomic(this.dir + '/status.json', JSON.stringify(this.current));
      }
      return '';
    }
  }

  private observeAuthorization(pending: VpnStatus): void {
    if (deviceInfo.sdkApiVersion < 26) {
      return;
    }
    this.clearAuthorization();
    this.authorizationPending = pending;
    try {
      const observer = vpnExtension.createVpnObserver();
      // Keep every observer strongly referenced. Releasing it to GC has
      // triggered a system SIGSEGV in DeleteVpnObserver on this device.
      this.authorizationObservers.push(observer);
      observer.onAuthorizationResult((allowed: boolean) => {
        this.handleAuthorizationResult(allowed);
      });
      this.authorization = observer;
    } catch {
      hilog.warn(0x1111, 'VelaVpn', 'Could not register VPN authorization observer');
    }
  }

  private handleAuthorizationResult(allowed: boolean): void {
    const pending = this.authorizationPending;
    this.authorizationPending = undefined;
    if (pending === undefined) {
      return;
    }
    const request = readRequest(this.dir);
    if (allowed || request?.id !== pending.id || request.cancelled || this.state().phase !== 'starting') {
      return;
    }
    try {
      request.cancelled = true;
      writeAtomic(this.dir + '/request.json', JSON.stringify(request));
      this.current = this.transition(pending, 'failed', 'VPN 授权未通过');
      writeAtomic(this.dir + '/status.json', JSON.stringify(this.current));
    } catch {
      hilog.warn(0x1111, 'VelaVpn', 'Could not store VPN authorization result');
    }
  }

  private clearAuthorization(): void {
    // The observer object itself stays in authorizationObservers so the native
    // finalizer cannot run while the process is alive.
    this.authorizationPending = undefined;
    const observer = this.authorization;
    this.authorization = undefined;
    try {
      observer?.offAuthorizationResult();
    } catch {
      hilog.warn(0x1111, 'VelaVpn', 'Could not clear VPN authorization observer');
    }
  }

  async disconnect(): Promise<void> {
    this.startGeneration++;
    const status = this.state();
    if (status.phase === 'starting' || status.phase === 'connected' || status.phase === 'stopping' || status.needsStop) {
      await this.stop(status);
    }
    const settled = this.state();
    if (settled.phase === 'idle' || (settled.phase === 'failed' && !settled.needsStop)) {
      this.current = undefined;
      this.routeCheck = '';
      unlinkIfPresent(this.dir + '/request.json');
      unlinkIfPresent(this.dir + '/status.json');
    }
  }

  private async stop(status: VpnStatus): Promise<string> {
    if (this.stopping !== undefined) {
      return await this.stopping;
    }
    this.stopping = this.stopSession(status);
    try {
      return await this.stopping;
    } finally {
      this.stopping = undefined;
    }
  }

  private async stopSession(status: VpnStatus): Promise<string> {
    const request = readRequest(this.dir);
    if (!request || request.id !== status.id) {
      return '找不到活动 VPN 会话';
    }
    this.clearAuthorization();
    try {
      request.cancelled = true;
      writeAtomic(this.dir + '/request.json', JSON.stringify(request));
      this.current = this.transition(status, 'stopping');
      if (status.phase === 'connected') {
        const deadline = Date.now() + 3000;
        while (Date.now() < deadline) {
          await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 200); });
          if (this.state().phase === 'idle') {
            return '';
          }
        }
      }
      await vpnExtension.stopVpnExtensionAbility(this.want);
    } catch (error) {
      const code = (error as BusinessError).code;
      hilog.warn(0x1111, 'VelaVpn', 'Stop request returned (%{public}d)', code ?? 0);
      if (code !== 16000001) {
        if (this.state().phase === 'idle') {
          return '';
        }
        this.current = this.transition(status, 'failed', '系统未确认 VPN 已停止，请重试' + (code ? '（' + code + '）' : ''));
        this.current.needsStop = true;
        this.current.stopFailed = true;
        writeAtomic(this.dir + '/status.json', JSON.stringify(this.current));
        return '';
      }
    }
    this.current = this.transition(status, 'idle');
    writeAtomic(this.dir + '/status.json', JSON.stringify(this.current));
    hilog.info(0x1111, 'VelaVpn', 'Stop completed');
    return '';
  }

  private transition(status: VpnStatus, phase: string, message: string = ''): VpnStatus {
    return {
      id: status.id, phase, message, node: status.node, at: Date.now(),
      up: 0, down: 0, total: status.total
    };
  }

  private canEditTunnel(): boolean {
    const status = this.state();
    return status.phase === 'idle' || (status.phase === 'failed' && !status.needsStop);
  }

  private async prepare(title: string, content: string, source: string, address?: string, usage: string = ''): Promise<string> {
    this.clearDraft();
    const id = Date.now().toString(36) + Math.random().toString(36).substring(2);
    const next = this.path(id);
    if (new util.TextEncoder().encodeInto(content).byteLength > MAX_PROFILE) {
      return '配置大小超过 2 MiB';
    }
    try {
      writeAtomic(next, content);
      const native = await this.loadNative();
      const result = JSON.parse(await native.inspectAsync(next, this.library.family)) as CoreReply;
      if (!result.nodes?.length) {
        return result.error ?? '配置没有可用节点';
      }
      const groups = result.groups ?? [];
      const info: ProfileInfo = { id, title: title.slice(0, 100), nodes: result.nodes, nodeTypes: result.nodeTypes, selected: 0,
        source, updatedAt: Date.now(), skipped: result.skipped,
        style: this.mode.profiles.reduce((max: number, entry: ProfileInfo) => Math.max(max, entry.style ?? 0), -1) + 1,
        groups, providers: result.providers ?? [], ruleCount: result.ruleCount ?? 0 };
      const amount = (key: string): number | undefined => {
        const value = new RegExp('(?:^|;)\\s*' + key + '\\s*=\\s*(\\d+)\\s*(?:;|$)', 'i').exec(usage);
        const count = Number(value?.[1]);
        return Number.isSafeInteger(count) ? count : undefined;
      };
      const quota = amount('total') ?? 0;
      if (quota > 0) {
        info.quota = quota;
      }
      const upload = amount('upload');
      const download = amount('download');
      if (upload !== undefined || download !== undefined) {
        const used = (upload ?? 0) + (download ?? 0);
        if (Number.isSafeInteger(used)) {
          info.used = used;
        }
      }
      const expiry = amount('expire') ?? 0;
      if (expiry > 0 && expiry < 8640000000000) {
        info.expires = expiry * 1000;
      }
      this.candidate = { info, url: address };
      return '';
    } finally {
      if (this.candidate?.info.id !== id) {
        this.removeProfileFile(id);
      }
    }
  }

  private async loadNative(): Promise<NativeInspector> {
    const loading: Promise<NativeModule> = import('libvpnbridge.so');
    const native = await loading;
    return native.default;
  }

  async readNodeTypes(id: string): Promise<Record<string, string>> {
    const profile = this.mode.profiles.find((item: ProfileInfo) => item.id === id);
    if (profile === undefined) {
      return {};
    }
    if (profile.nodeTypes !== undefined) {
      return profile.nodeTypes;
    }
    const native = await this.loadNative();
    const result = JSON.parse(await native.inspectAsync(this.path(id), this.library.family)) as CoreReply;
    return result.nodeTypes ?? {};
  }

  async readNodeEndpoints(id: string, names: string[]): Promise<Record<string, string>> {
    if (!/^[a-z0-9_-]+$/i.test(id) || !this.library.modes.some((mode: ModeLibrary) =>
      mode.profiles.some((profile: ProfileInfo) => profile.id === id))) {
      return {};
    }
    const query: NodeEndpointQuery = { path: this.path(id), names };
    const native = await this.loadNative();
    const result = JSON.parse(await native.coreOperation('nodeEndpoints', JSON.stringify(query))) as CoreOperationReply;
    return result.endpoints ?? {};
  }

  async readEndpointCountries(endpoints: string[]): Promise<Record<string, string>> {
    if (endpoints.length === 0) {
      return {};
    }
    const query: EndpointCountryQuery = { database: await prepareGeoIp(this.context, this.dir + '/core'), endpoints };
    const native = await this.loadNative();
    const result = JSON.parse(await native.coreOperation('endpointCountries', JSON.stringify(query))) as CoreOperationReply;
    return result.countries ?? {};
  }

  private async checkTraffic(): Promise<string> {
    const before = this.state();
    if (before.phase !== 'connected') {
      return '请先启动 VPN，再检测应用流量';
    }
    const vpn = readRequest(this.dir);
    const bundleName = this.want.bundleName ?? '';
    if ((vpn?.allowed?.length && !vpn.allowed.includes(bundleName)) || vpn?.bypass?.includes(bundleName)) {
      this.routeCheck = 'VelaLink 不在分流范围内，请用范围内的应用检测转发。';
      return '';
    }
    this.routeCheck = '';
    let responseCode = 0;
    let errorCode = 0;
    try {
      const request = http.createHttp();
      try {
        const response = await request.request('https://example.com/', {
          method: http.RequestMethod.GET, connectTimeout: 5000, readTimeout: 5000,
          usingCache: false, usingProxy: false, maxRedirects: 0, header: { 'Connection': 'close' }
        });
        responseCode = response.responseCode;
      } catch (error) {
        errorCode = (error as BusinessError).code ?? 0;
      } finally {
        request.destroy();
      }
      await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 1250); });
      const after = this.state();
      if (after.phase !== 'connected' || after.id !== before.id || after.node !== before.node) {
        return '';
      }
      const bytes = Math.max(0, after.total - before.total);
      const received = Math.max(0, (after.packetsIn ?? 0) - (before.packetsIn ?? 0));
      const sent = Math.max(0, (after.packetsOut ?? 0) - (before.packetsOut ?? 0));
      const result = responseCode === 200 ? 'HTTPS 请求成功' : responseCode ?
        'HTTPS 返回 ' + responseCode : 'HTTPS 请求失败' + (errorCode ? '（' + errorCode + '）' : '');
      this.routeCheck = result + ' · 同期隧道收发 ' + received + '/' + sent + ' 个包，核心流量增加 ' + formatBytes(bytes);
    } catch {
      this.routeCheck = '无法完成应用 HTTPS 检测';
    }
    return '';
  }

  private clearDraft(): void {
    if (this.candidate) {
      this.removeProfileFile(this.candidate.info.id);
      this.candidate = undefined;
    }
  }

  private commitDraft(title: string, previous?: ProfileInfo): string {
    const draft = this.candidate;
    if (!draft) {
      return '请先读取配置';
    }
    const info = draft.info;
    if (title.trim()) {
      info.title = title.trim().slice(0, 100);
    }
    const oldProfiles = this.mode.profiles;
    const oldActive = this.mode.active;
    if (previous) {
      info.style = previous.style;
      const retained = info.nodes.indexOf(previous.nodes[previous.selected]);
      info.selected = Math.max(0, retained);
      const kept: Record<string, string> = {};
      const oldSelections = this.explicitGroupSelections(previous);
      for (const group of info.groups ?? []) {
        const member = oldSelections[group.name];
        if (member !== undefined && group.members.includes(member) &&
          ['select', 'url-test', 'fallback'].includes(group.type)) {
          kept[group.name] = member;
          group.selected = member;
        }
      }
      if (Object.keys(kept).length > 0) {
        info.groupSelections = kept;
      }
      this.mode.profiles = oldProfiles.map((item: ProfileInfo) => item.id === previous.id ? info : item);
      if (oldActive === previous.id) {
        this.mode.active = info.id;
      }
    } else {
      this.mode.profiles = oldProfiles.concat(info);
      this.mode.active = oldActive || info.id;
    }
    try {
      if (draft.url) {
        writeAtomic(this.dir + '/source-' + info.id, draft.url);
      }
      const overrides = previous ? readText(this.path(previous.id) + '.rules') : '';
      if (overrides) {
        writeAtomic(this.path(info.id) + '.rules', overrides);
      }
      this.save();
    } catch (error) {
      this.mode.profiles = oldProfiles;
      this.mode.active = oldActive;
      unlinkIfPresent(this.dir + '/source-' + info.id);
      throw error as Error;
    }
    this.candidate = undefined;
    if (previous) {
      this.removeProfileFile(previous.id);
      unlinkIfPresent(this.dir + '/source-' + previous.id);
    }
    return '';
  }

  private async refresh(id: string): Promise<string> {
    if (this.candidate) {
      return '请先完成或关闭当前配置预览';
    }
    const lockedId = this.subscriptionInUse();
    if (lockedId === undefined || lockedId === id) {
      return '请断开 VPN 后刷新此订阅';
    }
    const previous = this.mode.profiles.find((item: ProfileInfo) => item.id === id);
    const address = previous ? readText(this.dir + '/source-' + previous.id) : '';
    if (!previous || !address) {
      return '找不到该订阅';
    }
    const downloaded = await this.download(address);
    try {
      const error = await this.prepare(previous.title, downloaded.content, '订阅', address, downloaded.usage);
      const draft = this.candidate as SavedProfile | undefined;
      if (!error && draft) {
        await this.validatedOverrides(this.path(draft.info.id), readText(this.path(previous.id) + '.rules'));
      }
      const currentLockedId = this.subscriptionInUse();
      if (currentLockedId === undefined || currentLockedId === id) {
        return '请断开 VPN 后刷新此订阅';
      }
      return error || this.commitDraft(previous.title, previous);
    } catch (error) {
      return (error as Error).message || '订阅刷新失败';
    } finally {
      this.clearDraft();
    }
  }

  private async validatedOverrides(path: string, text: string): Promise<string[]> {
    if (!text.trim()) {
      return [];
    }
    const native = await this.loadNative();
    const input: OverrideValidation = { path, text };
    const result = JSON.parse(await native.coreOperation('validateOverrides', JSON.stringify(input))) as CoreOperationReply;
    if (result.error) {
      throw new Error(result.error);
    }
    return result.overrides ?? [];
  }

  private async editProfile(command: ProfileCommand, overridesOnly: boolean): Promise<string> {
    const profile = this.mode.profiles.find((item: ProfileInfo) => item.id === command.id);
    if (!profile || !/^[a-z0-9_-]+$/i.test(command.id)) {
      return '配置已更新或移除，请重新打开配置详情';
    }
    if (overridesOnly) {
      if (this.mode.active === profile.id && !this.canEditTunnel()) {
        return '请断开 VPN 后保存当前配置的覆写规则';
      }
      try {
        const rules = await this.validatedOverrides(this.path(profile.id), command.text ?? '');
        writeAtomic(this.path(profile.id) + '.rules', rules.join('\n'));
        return '';
      } catch (error) {
        return (error as Error).message || '无法保存规则覆写';
      }
    }
    if (this.candidate) {
      return '请先完成配置导入';
    }
    try {
      const title = profile.title.slice(0, 96) + ' 副本';
      const error = await this.prepare(title, command.text ?? '', '文件');
      const draft = this.candidate as SavedProfile | undefined;
      if (error || draft === undefined) {
        return error || '无法保存配置副本';
      }
      const rules = await this.validatedOverrides(this.path(draft.info.id), readText(this.path(profile.id) + '.rules'));
      if (rules.length > 0) {
        writeAtomic(this.path(draft.info.id) + '.rules', rules.join('\n'));
      }
      return this.commitDraft(title);
    } catch (error) {
      return (error as Error).message || '无法保存配置副本';
    } finally {
      this.clearDraft();
    }
  }

  exportProfiles(): string {
    const archive: ProfileArchive = { format: 'velalink-profiles', version: 1, profiles: [] };
    for (let family = 0; family < this.library.modes.length; family++) {
      for (const profile of this.library.modes[family].profiles) {
        const content = readText(this.path(profile.id));
        if (!content) {
          throw new Error(`无法读取配置「${profile.title}」`);
        }
        archive.profiles.push({ family, title: profile.title, content, selected: profile.nodes[profile.selected],
          overrides: readText(this.path(profile.id) + '.rules'), subscription: readText(this.dir + '/source-' + profile.id) });
      }
    }
    if (archive.profiles.length === 0 || archive.profiles.length > 200) {
      throw new Error('一份备份须包含 1 至 200 份配置');
    }
    return JSON.stringify(archive);
  }

  private async restoreProfiles(text: string): Promise<string> {
    const encoder = new util.TextEncoder();
    if (!text || encoder.encodeInto(text).byteLength > MAX_PROFILE_ARCHIVE) {
      return '备份文件为空或超过 16 MiB';
    }
    const archive = JSON.parse(text) as ProfileArchive;
    if (archive?.format !== 'velalink-profiles' || archive.version !== 1 || !Array.isArray(archive.profiles) ||
      archive.profiles.length === 0 || archive.profiles.length > 200) {
      return '仅支持含有 1 至 200 份配置的 VelaLink 备份';
    }
    const batch = this.library.modes.map((mode: ModeLibrary) => mode.profiles.slice());
    const staged: string[] = [];
    let committed = false;
    const native = await this.loadNative();
    try {
      for (const item of archive.profiles) {
        if (!item || ![0, 1].includes(item.family) || typeof item.title !== 'string' ||
          typeof item.content !== 'string' || !item.content.trim() || encoder.encodeInto(item.content).byteLength > MAX_PROFILE ||
          (item.overrides !== undefined && typeof item.overrides !== 'string') ||
          (item.subscription && (typeof item.subscription !== 'string' || !/^https?:\/\//i.test(item.subscription)))) {
          return '有一份备份配置格式无效';
        }
        const id = Date.now().toString(36) + Math.random().toString(36).substring(2);
        staged.push(id);
        const path = this.path(id);
        writeAtomic(path, item.content);
        const inspected = JSON.parse(await native.inspectAsync(path, item.family)) as CoreReply;
        if (!inspected.nodes?.length) {
          return `「${item.title.slice(0, 50)}」无法恢复，${inspected.error ?? '没有可用节点'}`;
        }
        const rules = await this.validatedOverrides(path, item.overrides ?? '');
        if (rules.length > 0) {
          writeAtomic(path + '.rules', rules.join('\n'));
        }
        if (item.subscription) {
          writeAtomic(this.dir + '/source-' + id, item.subscription);
        }
        const profiles = batch[item.family];
        const style = profiles.reduce((max: number, profile: ProfileInfo) => Math.max(max, profile.style ?? 0), -1) + 1;
        const restored: ProfileInfo = { id, title: item.title.trim().slice(0, 100) || '恢复的配置', nodes: inspected.nodes,
          nodeTypes: inspected.nodeTypes,
          selected: Math.max(0, inspected.nodes.indexOf(item.selected ?? '')), source: item.subscription ? '订阅' : '文件',
          updatedAt: Date.now(), style, groups: inspected.groups, providers: inspected.providers,
          ruleCount: inspected.ruleCount, skipped: inspected.skipped };
        profiles.push(restored);
      }
      const next: Library = { family: this.library.family, modes: this.library.modes.map((mode: ModeLibrary, family: number) => {
        const saved = JSON.parse(JSON.stringify(mode)) as ModeLibrary;
        saved.profiles = batch[family];
        saved.active = saved.active || saved.profiles[0]?.id || '';
        return saved;
      }) };
      writeAtomic(this.dir + '/library.json', JSON.stringify(next));
      this.library = next;
      committed = true;
      return '';
    } catch (error) {
      return (error as Error).message || '无法恢复配置';
    } finally {
      if (!committed) {
        for (const id of staged) {
          this.removeProfileFile(id);
          unlinkIfPresent(this.dir + '/source-' + id);
        }
      }
    }
  }

  private subscriptionInUse(): string | undefined {
    const status = this.state();
    if (status.phase === 'idle' || (status.phase === 'failed' && !status.needsStop)) {
      return '';
    }
    if (status.phase === 'connected' && !status.needsStop) {
      const request = readRequest(this.dir);
      if (request?.id === status.id && !request.cancelled) {
        return request.configId;
      }
    }
    return undefined;
  }

  private dueSubscriptions(onStart: boolean): ProfileInfo[] {
    const interval = this.mode.updateInterval ?? 0;
    const force = onStart && this.mode.updateOnStart === true;
    const lockedId = this.subscriptionInUse();
    if (lockedId === undefined || interval <= 0) {
      return [];
    }
    const now = Date.now();
    return this.mode.profiles.filter((profile: ProfileInfo) => profile.source === '订阅' && profile.id !== lockedId &&
      (force || now - (profile.updatedAt ?? 0) >= interval * 60000));
  }

  canAutoRefresh(onStart: boolean): boolean {
    return !this.busy && this.candidate === undefined && this.dueSubscriptions(onStart).length > 0;
  }

  private async autoRefreshDue(onStart: boolean): Promise<string> {
    let firstError = '';
    for (const profile of this.dueSubscriptions(onStart)) {
      const address = readText(this.dir + '/source-' + profile.id);
      if (address.length === 0) {
        continue;
      }
      let error = '';
      try {
        error = await this.refresh(profile.id);
      } catch {
        error = '订阅自动刷新失败';
      }
      if (error) {
        hilog.warn(0x1111, 'VelaVpn', 'Automatic subscription refresh failed');
        firstError = firstError || error;
      }
    }
    return firstError;
  }

  async readLogs(offset: number): Promise<LogRead> {
    const native = await this.loadNative();
    return JSON.parse(native.logs(this.dir + '/core', offset.toString())) as LogRead;
  }

  async clearLogs(): Promise<string> {
    const native = await this.loadNative();
    return (JSON.parse(native.clearLogs(this.dir + '/core')) as LogRead).error ?? '';
  }

  private manage(action: string, value: ProfileCommand): string {
    const profiles = this.mode.profiles.slice();
    const index = profiles.findIndex((item: ProfileInfo) => item.id === value.id);
    if (index < 0) {
      return '找不到该配置';
    }
    if (action === 'remove') {
      if (value.id === this.mode.active && !this.canEditTunnel()) {
        return '请先断开 VPN，再移除当前配置';
      }
      profiles.splice(index, 1);
    } else if (action === 'rename') {
      const title = (value.text ?? '').trim().slice(0, 100);
      if (!title) {
        return '请输入配置名称';
      }
      const next = profiles[index];
      profiles[index] = { id: next.id, nodes: next.nodes, nodeTypes: next.nodeTypes, selected: next.selected, title, source: next.source,
        updatedAt: next.updatedAt, skipped: next.skipped, quota: next.quota, used: next.used, expires: next.expires,
        style: next.style, groups: next.groups, groupSelections: next.groupSelections, providers: next.providers,
        ruleCount: next.ruleCount };
    } else {
      const destination = index + (value.index === -1 ? -1 : 1);
      if (destination < 0 || destination >= profiles.length) {
        return '';
      }
      const item = profiles[index];
      profiles[index] = profiles[destination];
      profiles[destination] = item;
    }
    this.mode.profiles = profiles;
    if (!profiles.some((item: ProfileInfo) => item.id === this.mode.active)) {
      this.mode.active = profiles[0]?.id ?? '';
    }
    this.save();
    if (action === 'remove') {
      this.removeProfileFile(value.id);
      unlinkIfPresent(this.dir + '/source-' + value.id);
    }
    return '';
  }

  async coreOperation(operation: CoreOperation): Promise<CoreOperationReply> {
    if (operation.action === 'version') {
      const bridge = await this.loadNative();
      return JSON.parse(await bridge.coreOperation(operation.action, operation.value)) as CoreOperationReply;
    }
    if (operation.action === 'readGroup') {
      const input = JSON.parse(operation.value) as ProfileCommand;
      return await this.profileGroupOperation('readGroup', input.id, {
        name: input.text ?? '', type: '', existing: true
      });
    }
    if (operation.action === 'groups') {
      if (this.mode.active !== operation.value || this.library.family !== 0 || this.mode.policy === 2) {
        return { error: '当前会话未运行这份代理配置' };
      }
      operation.value = this.path(operation.value);
    }
    const reply = await this.command('core', '', JSON.stringify(operation));
    return reply.core ?? { error: reply.error ?? '核心没有返回结果' };
  }

  private async profileGroupOperation(action: string, id: string, group: ProfileGroupEdit): Promise<CoreOperationReply> {
    if (!/^[a-z0-9_-]+$/i.test(id) || !this.mode.profiles.some((profile: ProfileInfo) => profile.id === id)) {
      return { error: '配置已更新或移除' };
    }
    const native = await this.loadNative();
    group.path = this.path(id);
    return JSON.parse(await native.coreOperation(action, JSON.stringify(group))) as CoreOperationReply;
  }

  private async saveGroup(command: ProfileCommand): Promise<string> {
    const group = JSON.parse(command.text ?? '') as ProfileGroupEdit;
    const result = await this.profileGroupOperation('editGroup', command.id, group);
    if (!result.source) {
      return result.error ?? '无法保存代理组';
    }
    return await this.editProfile({ id: command.id, text: result.source }, false);
  }

  private async command(action: string, path: string, value: string): Promise<CommandReply> {
    if (this.commandInFlight) {
      return { id: '', error: '当前内核操作正在处理，请稍后重试' };
    }
    const status = this.state();
    if (status.phase !== 'connected') {
      return { id: '', error: 'VPN 当前未连接' };
    }
    const id = Date.now().toString(36) + Math.random().toString(36).substring(2);
    const command: ServiceCommand = { id, session: status.id, action, path, value, family: this.library.family };
    this.commandInFlight = true;
    try {
      writeAtomic(this.dir + '/command.json', JSON.stringify(command));
      const deadline = Date.now() + (action === 'probe' || action === 'core' ? 40000 : 10000);
      while (Date.now() < deadline) {
        await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 200); });
        const current = this.state();
        if (current.phase !== 'connected' || current.id !== status.id) {
          break;
        }
        const raw = readText(this.dir + '/command-result.json');
        if (raw) {
          const result = JSON.parse(raw) as CommandReply;
          if (result.id === id) {
            return result;
          }
        }
      }
      return { id, error: 'VPN 未能完成操作，请重试' };
    } finally {
      this.commandInFlight = false;
    }
  }

  private async runProbe(profileId: string, nodes: string[], kind: string): Promise<CommandReply> {
    const path = profileId.length > 0 ? this.path(profileId) : '';
    const query = (kind.length > 0 ? kind + ':' : '') + JSON.stringify(nodes);
    let result: CommandReply;
    if (this.state().phase === 'connected') {
      result = await this.command('probe', path, query);
    } else {
      const core = JSON.parse(await (await this.loadNative()).probe(path, query, this.library.family)) as CoreReply;
      result = { id: '', error: core.error, delays: core.delays };
    }
    if (!result.error && result.delays) {
      const updated: Record<string, number> = {};
      for (const key of Object.keys(this.delays)) {
        updated[key] = this.delays[key];
      }
      const prefix = (kind.length > 0 ? kind + ':' : '') + profileId + ':';
      for (const node of Object.keys(result.delays)) {
        updated[prefix + node] = result.delays[node];
      }
      this.delays = updated;
    }
    return result;
  }

  private async pickStartNode(profile: ProfileInfo, generation: number): Promise<string> {
    const primary = profile.nodes[profile.selected];
    const strategy = this.mode.nodeStrategy ?? NODE_MANUAL;
    if (strategy === NODE_MANUAL) {
      return primary;
    }
    const nodes = rankedNodes(profile.nodes, primary);
    for (let index = 0; index < nodes.length; index += PROBE_BATCH_SIZE) {
      const batch = nodes.slice(index, index + PROBE_BATCH_SIZE);
      const result = await this.runProbe(profile.id, batch, '');
      if (generation !== this.startGeneration) {
        return '';
      }
      if (result.error || result.delays === undefined) {
        return primary;
      }
      const candidate = chooseNode(batch, strategy, result.delays);
      if (candidate.length > 0) {
        return candidate;
      }
      if (!allNodesUnavailable(batch, result.delays)) {
        return primary;
      }
    }
    return primary;
  }

  async checkNodeHealth(): Promise<NodeHealthUpdate | undefined> {
    const profile = this.profile;
    const status = this.state();
    const direct = this.library.family === 0 && this.mode.policy === 2;
    if (this.busy || direct || profile === undefined || profile.nodes.length === 0 ||
      status.phase === 'starting' || status.phase === 'stopping' || status.needsStop) {
      return undefined;
    }
    this.busy = true;
    try {
      return await this.scanHealth(profile, status);
    } finally {
      this.busy = false;
    }
  }

  private async scanHealth(profile: ProfileInfo, status: VpnStatus): Promise<NodeHealthUpdate | undefined> {
    const primary = profile.nodes[profile.selected] ?? profile.nodes[0];
    const managedByGroups = this.library.family === 0 && (profile.groups?.length ?? 0) > 0;
    const strategy = managedByGroups ? NODE_MANUAL : this.mode.nodeStrategy ?? NODE_MANUAL;
    const connected = status.phase === 'connected';
    const nodes = rankedNodes(profile.nodes, connected ? status.node : primary);
    const key = profile.id + ':' + primary + ':' + status.id + ':' + status.phase + ':' + status.node;
    if (this.healthKey !== key) {
      this.healthKey = key;
      this.healthIndex = 0;
      this.healthDelays = {};
    }
    const batch = nodes.slice(this.healthIndex, this.healthIndex + HEALTH_BATCH_SIZE);
    const result = await this.runProbe(profile.id, batch, '');
    const after = this.state();
    if (result.error || !result.delays || after.id !== status.id || after.phase !== status.phase) {
      this.healthKey = '';
      return undefined;
    }
    for (const name of Object.keys(result.delays)) {
      this.healthDelays[name] = result.delays[name];
    }
    this.healthIndex += batch.length;
    const scannedAll = this.healthIndex >= nodes.length;
    const reachable = batch.some((name: string) => this.healthDelays[name] > 0);
    const complete = scannedAll || (reachable && (!connected || strategy === NODE_MANUAL ||
      (strategy === NODE_FALLBACK && this.healthDelays[status.node] > 0)));
    if (connected && strategy !== NODE_MANUAL) {
      const current = this.healthDelays[status.node];
      const candidate = chooseNode(rankedNodes(profile.nodes, primary), strategy, this.healthDelays);
      const better = complete && strategy === NODE_AUTO && current > 0 &&
        this.healthDelays[candidate] < current * 0.75 && current - this.healthDelays[candidate] >= 50;
      if (candidate.length > 0 && candidate !== status.node && (current <= 0 || better)) {
        await this.command('switch', this.path(profile.id), candidate);
      }
    }
    const unavailable = scannedAll && allNodesUnavailable(nodes, this.healthDelays);
    if (complete) {
      this.healthKey = '';
    }
    const nextCheck = complete ? (connected ? (unavailable ? 45000 : 120000) :
      (this.mode.autoProbe ? 60000 : 600000)) : 3000;
    return { profileId: profile.id, profileTitle: profile.title, unavailable, reachable, nextCheck };
  }

  private async probe(command: ProfileCommand): Promise<string> {
    const profile = this.mode.profiles.find((item: ProfileInfo) => item.id === command.id);
    if (command.id && !profile) {
      return '找不到要测速的配置';
    }
    const names = profile?.nodes ?? [];
    const selected = command.index ?? -1;
    const kind = command.text === 'ipv4' || command.text === 'ipv6' || command.text === 'entry' ? command.text : '';
    const targets = selected >= 0 ? names.slice(selected, selected + 1) : names;
    const batches = profile ? Math.ceil(targets.length / PROBE_BATCH_SIZE) : 1;
    for (let index = 0; index < batches; index++) {
      const connected = this.state().phase === 'connected';
      const result = await this.runProbe(command.id, targets.slice(index * PROBE_BATCH_SIZE, (index + 1) * PROBE_BATCH_SIZE), kind);
      if (result.error) {
        return result.error;
      }
      if (connected && this.state().phase !== 'connected') {
        break;
      }
    }
    return '';
  }

  private async configure(action: string, value: string): Promise<string> {
    if (action === 'autoProbe') {
      this.mode.autoProbe = value === 'true';
    } else if (action === 'updateInterval') {
      const interval = Number(value);
      if (![0, 360, 720, 1440].includes(interval)) {
        return '无效的自动更新间隔';
      }
      this.mode.updateInterval = interval;
      if (interval > 0) {
        this.mode.lastUpdateInterval = interval;
      } else {
        this.mode.updateOnStart = false;
      }
    } else if (action === 'updateOnStart') {
      this.mode.updateOnStart = value === 'true' && (this.mode.updateInterval ?? 0) > 0;
    } else if (action === 'logLevel') {
      if (!['debug', 'info', 'warning', 'error', 'silent'].includes(value)) {
        return '无效的日志级别';
      }
      this.mode.logLevel = value;
    } else if (action === 'dns') {
      const dns = JSON.parse(value) as DnsSettings;
      if (dns.mode !== 'fake-ip' && dns.mode !== 'redir-host') {
        return '无效的 DNS 模式';
      }
      if (dns.servers.length > 8 || dns.fallback.length > 8 || dns.fakeIpFilter.length > 64) {
        return 'DNS 配置项过多';
      }
      for (const server of dns.servers) {
        if (server.trim().length === 0 || server.length > 256) {
          return 'DNS 服务器地址无效';
        }
      }
      for (const server of dns.fallback) {
        if (server.trim().length === 0 || server.length > 256) {
          return '备用 DNS 地址无效';
        }
      }
      const policies = dns.policies ?? {};
      const domains = Object.keys(policies);
      if (domains.length > 64 || domains.some((domain: string) =>
        !domainPattern(domain) || !policies[domain] || policies[domain].length > 256)) {
        return 'DNS 域名策略无效或超过 64 条';
      }
      this.mode.dnsMode = dns.mode;
      this.mode.dnsServers = dns.servers;
      this.mode.dnsFallback = dns.fallback;
      this.mode.fakeIpFilter = dns.fakeIpFilter;
      this.mode.dnsPolicies = policies;
      this.mode.sniffer = dns.sniffer;
      this.mode.profileNetwork = dns.profileNetwork === true;
    } else if (action === 'mixedPort') {
      const port = Number(value);
      if (!Number.isInteger(port) || (port !== 0 && (port < 1024 || port > 65535))) {
        return '本地代理端口应为 1024 至 65535，0 为关闭';
      }
      this.mode.mixedPort = port;
    } else if (action === 'tunStack') {
      if (!['gvisor', 'system', 'mixed'].includes(value)) {
        return '无效的 TUN 协议栈';
      }
      this.mode.tunStack = value;
    } else if (action === 'nodeStrategy') {
      const strategy = Number(value);
      if (![NODE_MANUAL, NODE_AUTO, NODE_FALLBACK].includes(strategy)) {
        return '无效的节点选择策略';
      }
      this.mode.nodeStrategy = strategy;
    } else if (action === 'mtu') {
      const mtu = Number(value);
      if (!Number.isInteger(mtu) || mtu < 1280 || mtu > 1500) {
        return 'MTU 请输入 1280 至 1500 的整数';
      }
      this.mode.mtu = mtu;
    } else if (action === 'apps') {
      const settings = JSON.parse(value) as AppSettings;
      if ((settings.fallback !== 'relay' && settings.fallback !== 'direct') || settings.apps.length > 256) {
        return '应用分流策略无效';
      }
      const bundles: string[] = [];
      for (const rule of settings.apps) {
        if (!/^[a-zA-Z0-9_]+(\.[a-zA-Z0-9_]+)+$/.test(rule.bundle) || rule.bundle.length > 255 ||
          bundles.includes(rule.bundle) || (rule.route !== 'direct' && rule.route !== 'relay')) {
          return '应用包名或规则无效，请检查是否重复';
        }
        bundles.push(rule.bundle);
      }
      this.mode.appDefault = settings.fallback;
      this.mode.apps = settings.apps;
    } else {
      const mode = Number(value);
      if (action === 'family' && (mode === 0 || mode === 1)) {
        if (mode === this.library.family) {
          return '';
        }
        if (!this.canEditTunnel()) {
          const status = this.state();
          if (status.phase !== 'stopping') {
            const error = await this.stop(status);
            if (error) {
              return error;
            }
          }
          const deadline = Date.now() + 8000;
          while (!this.canEditTunnel() && Date.now() < deadline) {
            await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 200); });
          }
          if (!this.canEditTunnel()) {
            return '当前 VPN 尚未停止，网络模式未切换';
          }
        }
        this.library.family = mode;
        this.clearDraft();
      } else if (action === 'policy' && Number.isInteger(mode) && mode >= 0 && mode <= 2) {
        if (!this.canEditTunnel()) {
          return '请断开 VPN 后切换代理策略';
        }
        this.mode.policy = mode;
      }
    }
    this.save();
    return '';
  }

  async action(action: string, value: string): Promise<string> {
    if (action === 'toggle') {
      return await this.toggle();
    }
    if (action === 'routeCheck') {
      return await this.checkTraffic();
    }
    if (action === 'autoRefresh' && !this.canAutoRefresh(value === 'startup')) {
      return '';
    }
    if (action === 'import') {
      return await this.importText(value);
    }
    if (this.busy) {
      return '当前操作正在处理';
    }
    this.busy = true;
    const before = readText(this.dir + '/library.json');
    try {
      switch (action) {
        case 'autoRefresh':
          return await this.autoRefreshDue(value === 'startup');
        case 'select':
          return await this.select(JSON.parse(value) as ProfileCommand);
        case 'selectGroup':
          return await this.selectGroup(JSON.parse(value) as GroupSelectCommand);
        case 'probe':
          return await this.probe(JSON.parse(value) as ProfileCommand);
        case 'verify':
          return (await this.command('verify', '', '')).error ?? '';
        case 'close':
          if (value !== '*' && !/^[a-f\d-]{36}$/i.test(value)) {
            return '连接标识无效';
          }
          return (await this.command('close', '', value)).error ?? '';
        case 'refresh':
          return await this.refresh(value);
        case 'saveProfileCopy':
        case 'saveRuleOverrides':
          return await this.editProfile(JSON.parse(value) as ProfileCommand, action === 'saveRuleOverrides');
        case 'saveProxyGroup':
          return await this.saveGroup(JSON.parse(value) as ProfileCommand);
        case 'restoreProfiles':
          return await this.restoreProfiles(value);
        case 'confirm':
          return this.commitDraft(value);
        case 'discard':
          this.clearDraft();
          return '';
        case 'remove':
        case 'rename':
        case 'move':
          return this.manage(action, JSON.parse(value) as ProfileCommand);
        case 'family':
        case 'policy':
        case 'autoProbe':
        case 'updateInterval':
        case 'updateOnStart':
        case 'logLevel':
        case 'dns':
        case 'mixedPort':
        case 'tunStack':
        case 'nodeStrategy':
        case 'mtu':
        case 'apps':
          return await this.configure(action, value);
        default:
          return '不支持的操作';
      }
    } catch {
      this.library = before ? JSON.parse(before) as Library : { family: 0, modes: [this.emptyMode(), this.emptyMode()] };
      return '无法完成操作，请检查配置和网络后重试';
    } finally {
      this.busy = false;
    }
  }
}
