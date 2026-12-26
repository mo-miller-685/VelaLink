import { Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { connection, vpnExtension, VpnExtensionAbility } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import bridge from 'libvpnbridge.so';
import { CommandReply, CoreOperation, CoreOperationReply, CoreReply, ensureDir,
  GroupSelectionPayload, NetworkOptions, readRequest, readText, ServiceCommand,
  TrafficBucket, VpnRequest, VpnStatus, writeAtomic } from './VpnFiles';

import { prepareGeoIp } from './GeoIpAssets';

function defaultRoute(address: string, family: number): connection.RouteInfo {
  return {
    interface: '',
    destination: { address: { address, family }, prefixLength: 0 },
    gateway: { address, family },
    hasGateway: false,
    isDefaultRoute: true
  };
}

function vpnConfig(request: VpnRequest): vpnExtension.VpnConfig {
  const config: vpnExtension.VpnConfig = {
    addresses: [{ address: { address: '198.18.0.1', family: 1 }, prefixLength: 30 }],
    routes: [defaultRoute('0.0.0.0', 1)],
    mtu: request.mtu ?? 1400,
    isIPv4Accepted: true,
    isIPv6Accepted: true
  };
  if (request.mode !== 3) {
    config.addresses.push({ address: { address: 'fd7a:115c:a1e0::1', family: 2 }, prefixLength: 126 });
    config.routes?.push(defaultRoute('::', 2));
    config.dnsAddresses = ['198.18.0.2'];
  }
  if (request.allowed?.length) {
    config.trustedApplications = request.allowed;
  } else if (request.bypass?.length) {
    config.blockedApplications = request.bypass;
  }
  return config;
}

export default class VelaVpnAbility extends VpnExtensionAbility {
  private conn?: vpnExtension.VpnConnection;
  private stopped = false;
  private starting = false;
  private running = false;
  private failed = false;
  private heartbeat = -1;
  private id = '';
  private node = '';
  private bundleName = '';
  private family = 0;
  private mixedPort = 0;
  private commandId = '';
  private commandRunning = false;
  private history: TrafficBucket[] = [];
  private trafficUp = 0;
  private trafficDown = 0;
  private total = 0;
  private historyWritten = 0;
  private verification = 'verifying';
  private verificationMessage = '';
  private verificationVersion = 0;

  onCreate(want: Want): void {
    const supplied = typeof want.parameters?.sessionId === 'string' ? want.parameters.sessionId : '';
    const request = readRequest(this.dir);
    this.id = supplied || request?.id || '';
    this.bundleName = want.bundleName ?? this.context.applicationInfo.name;
    hilog.info(0x1111, 'VelaVpn', 'Extension created; request=%{public}s, want ID=%{public}s',
      request ? 'available' : 'absent', supplied ? 'present' : 'absent');
    this.launch();
  }

  onDestroy(): void {
    this.stopped = true;
    clearInterval(this.heartbeat);
    if (!this.starting) {
      this.finishDestroy();
    }
  }

  private async finishDestroy(): Promise<void> {
    await this.release();
    if (!this.failed) {
      this.publish('idle');
    }
  }

  private get dir(): string {
    return this.context.filesDir + '/velavpn';
  }

  private cancelled(): boolean {
    const request = readRequest(this.dir);
    return this.stopped || request?.id !== this.id || request.cancelled ||
      (request.ownerPid !== undefined && bridge.ownerExited(request.ownerPid));
  }

  private async launch(): Promise<void> {
    const request = readRequest(this.dir);
    if (!this.id || request?.id !== this.id || request.cancelled) {
      this.endAbility();
      return;
    }
    this.node = request.node;
    this.family = request.mode === 3 ? 1 : 0;
    try {
      const stored = readText(this.dir + '/traffic-' + this.family + '.json');
      this.history = stored ? JSON.parse(stored) as TrafficBucket[] : [];
    } catch {
      this.history = [];
    }
    this.starting = true;
    let stage = '读取系统网络';
    try {
      this.publish('starting');
      const network = await connection.getDefaultNet();
      // getDefaultNet returns the default Internet network with VPN excluded.
      const properties = await connection.getConnectionProperties(network);
      const dns: string[] = properties.dnses.map((server: connection.NetAddress) => server.address)
        .filter((address: string) => address.length > 0).slice(0, 4);
      if (!dns.length && request.mode !== 3) {
        throw new Error('系统网络没有可用的 DNS');
      }
      if (this.cancelled()) {
        return;
      }
      stage = '准备内核运行数据';
      const coreHome = this.dir + '/core';
      ensureDir(coreHome);
      if (request.mode === 0 || (request.mode !== 3 && request.dnsFallback?.length)) {
        await prepareGeoIp(this.context, coreHome);
        if (this.cancelled()) {
          return;
        }
      }
      stage = '初始化系统 VPN';
      this.conn = vpnExtension.createVpnConnection(this.context);
      stage = '创建系统虚拟网卡';
      const fd = await this.conn.create(vpnConfig(request));
      if (this.cancelled()) {
        return;
      }
      stage = '保护核心出站连接';
      await this.conn.protectProcessNet();
      if (this.cancelled()) {
        return;
      }
      const options: NetworkOptions = { dns, mtu: request.mtu ?? 1400, netId: network.netId,
        logLevel: request.logLevel ?? 'info', dnsMode: request.dnsMode ?? 'redir-host',
        dnsServers: request.dnsServers ?? [], dnsFallback: request.dnsFallback ?? [],
        dnsPolicies: request.dnsPolicies,
        profileNetwork: request.profileNetwork,
        fakeIpFilter: request.fakeIpFilter ?? [], sniffer: request.sniffer ?? false,
        tunStack: request.tunStack ?? 'gvisor', mixedPort: request.mixedPort, selections: request.selections };
      stage = '启动 mihomo 隧道';
      hilog.info(0x1111, 'VelaVpn', 'Virtual interface created; starting mihomo');
      const startup: Promise<string> = bridge.start(this.dir + '/profile-' + request.configId + '.yaml', request.node, coreHome,
        fd, request.mode, JSON.stringify(options));
      const data = await startup;
      const result = JSON.parse(data) as CoreReply;
      if (result.error) {
        throw new Error(result.error);
      }
      this.mixedPort = result.mixedPort ?? 0;
      this.running = true;
      if (this.cancelled()) {
        return;
      }
      this.verifyOutbound();
      hilog.info(0x1111, 'VelaVpn', 'VPN tunnel started');
      this.heartbeat = setInterval(() => {
        if (this.cancelled()) {
          clearInterval(this.heartbeat);
          hilog.info(0x1111, 'VelaVpn', 'Closing VPN session after cancellation or owner exit');
          this.finishDestroy().then(() => this.endAbility());
          return;
        }
        this.publish('connected');
        this.processCommand();
      }, 1000);
    } catch (error) {
      if (!this.cancelled()) {
        this.failed = true;
        const code = (error as BusinessError).code;
        const message = code ? stage + '失败（' + code + '）' : (error as Error).message;
        hilog.warn(0x1111, 'VelaVpn', 'Startup failed in %{public}s (%{public}d)', stage, code ?? 0);
        this.publish('failed', message || '核心启动失败');
      }
    } finally {
      this.starting = false;
      if (this.failed || this.cancelled() || !this.running) {
        await this.release();
        if (!this.failed) {
          this.publish('idle');
        }
        this.endAbility();
      }
    }
  }

  private async release(): Promise<void> {
    const conn = this.conn;
    this.conn = undefined;
    try {
      if (this.running) {
        const stats = JSON.parse(bridge.stats()) as CoreReply;
        this.recordTraffic(stats, true);
        this.total = stats.total;
      }
    } catch {
      hilog.warn(0x1111, 'VelaVpn', 'Could not save final traffic statistics');
    } finally {
      if (this.running) {
        this.running = false;
        try {
          bridge.stop();
        } catch {
          hilog.warn(0x1111, 'VelaVpn', 'Could not close core tunnel');
        }
      }
      if (conn) {
        try {
          await conn.destroy();
        } catch (error) {
          hilog.warn(0x1111, 'VelaVpn', 'VPN interface cleanup failed (%{public}d)', (error as BusinessError).code ?? 0);
        }
      }
    }
  }

  private async processCommand(): Promise<void> {
    if (this.commandRunning) {
      return;
    }
    const raw = readText(this.dir + '/command.json');
    if (!raw) {
      return;
    }
    const command = JSON.parse(raw) as ServiceCommand;
    if (command.session !== this.id || command.id === this.commandId) {
      return;
    }
    this.commandRunning = true;
    this.commandId = command.id;
    const reply: CommandReply = { id: command.id };
    try {
      if (command.action === 'close') {
        bridge.closeFlow(command.value);
      } else if (command.action === 'verify') {
        this.verifyOutbound();
      } else if (command.action === 'core') {
        const operation = JSON.parse(command.value) as CoreOperation;
        reply.core = JSON.parse(await bridge.coreOperation(operation.action, operation.value)) as CoreOperationReply;
      } else if (command.action === 'selectGroup') {
        const payload = JSON.parse(command.value) as GroupSelectionPayload;
        const result = JSON.parse(await bridge.selectGroup(command.path, payload.group, payload.member)) as CoreReply;
        reply.error = result.error;
        if (!result.error) {
          this.node = result.node ?? this.node;
          this.verifyOutbound();
        }
      } else if (command.action === 'switch' || command.action === 'probe') {
        const operation: Promise<string> = command.action === 'switch' ?
          bridge.switchNode(command.path, command.value) : bridge.probe(command.path, command.value, command.family);
        const result = JSON.parse(await operation) as CoreReply;
        reply.error = result.error;
        reply.delays = result.delays;
        reply.selectedGroup = result.selectedGroup;
        if (command.action === 'switch' && !result.error) {
          this.node = command.value;
          this.verifyOutbound();
        }
      } else {
        reply.error = '不支持的 VPN 操作';
      }
    } catch {
      reply.error = '核心操作失败';
    } finally {
      this.commandRunning = false;
      if (!this.cancelled()) {
        try {
          writeAtomic(this.dir + '/command-result.json', JSON.stringify(reply));
        } catch {
          hilog.warn(0x1111, 'VelaVpn', 'Could not write core operation result');
        }
      }
    }
  }

  private async verifyOutbound(): Promise<void> {
    const version = ++this.verificationVersion;
    this.verification = 'verifying';
    this.verificationMessage = '';
    this.publish('connected');
    let verdict = 'unverified';
    let message = 'HTTPS 检测未通过';
    try {
      const pending: Promise<string> = bridge.probe('', 'active', this.family);
      const result = JSON.parse(await pending) as CoreReply;
      if (result.verifiedDelay) {
        verdict = 'verified';
        message = '按当前规则访问 HTTPS 成功 · ' + result.verifiedDelay + ' ms';
      } else if (result.error) {
        message = result.error;
      }
    } catch {
      message = '无法完成 HTTPS 验证';
    }
    if (version === this.verificationVersion && this.running && !this.cancelled()) {
      this.verification = verdict;
      this.verificationMessage = message;
      hilog.info(0x1111, 'VelaVpn', 'Outbound HTTPS verification: %{public}s (%{public}s)', verdict, message);
      this.publish('connected');
    }
  }

  private recordTraffic(stats: CoreReply, force: boolean): void {
    const now = Date.now();
    const hour = 3600000;
    const at = Math.floor(now / hour) * hour;
    const upload = stats.upload ?? 0;
    const download = stats.download ?? 0;
    let bucket = this.history[this.history.length - 1];
    if (!bucket || bucket.at !== at) {
      bucket = { at, up: 0, down: 0 };
      this.history = this.history.filter((item: TrafficBucket) => item.at >= at - 743 * hour);
      this.history.push(bucket);
    }
    bucket.up += Math.max(0, upload - this.trafficUp);
    bucket.down += Math.max(0, download - this.trafficDown);
    this.trafficUp = upload;
    this.trafficDown = download;
    if (force || now - this.historyWritten >= 10000) {
      try {
        writeAtomic(this.dir + '/traffic-' + this.family + '.json', JSON.stringify(this.history));
        this.historyWritten = now;
      } catch {
        hilog.warn(0x1111, 'VelaVpn', 'Could not store traffic history');
      }
    }
  }

  private endAbility(): void {
    if (this.stopped) {
      return;
    }
    const want: Want = { bundleName: this.bundleName, abilityName: 'VelaVpnAbility' };
    vpnExtension.stopVpnExtensionAbility(want).catch(() => {
      hilog.warn(0x1111, 'VelaVpn', 'VPN extension stop request did not complete');
    });
  }

  private publish(phase: string, message: string = ''): void {
    if (!this.id || readRequest(this.dir)?.id !== this.id) {
      return;
    }
    try {
      const stats = this.running ? JSON.parse(bridge.stats()) as CoreReply : undefined;
      if (stats) {
        this.recordTraffic(stats, false);
      }
      const status: VpnStatus = {
        id: this.id, phase, message, node: this.node, at: Date.now(),
        up: stats?.up ?? 0, down: stats?.down ?? 0, total: stats?.total ?? this.total,
        flows: stats?.flows, count: stats?.count, packetsIn: stats?.packetsIn, packetsOut: stats?.packetsOut,
        mixedPort: phase === 'connected' ? this.mixedPort : undefined,
        verification: phase === 'connected' ? this.verification : undefined,
        verificationMessage: phase === 'connected' ? this.verificationMessage : undefined
      };
      writeAtomic(this.dir + '/status.json', JSON.stringify(status));
    } catch {
      hilog.warn(0x1111, 'VelaVpn', 'Could not write session status');
    }
  }
}
