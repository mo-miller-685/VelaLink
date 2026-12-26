import { common } from '@kit.AbilityKit';
import { AppRule, ModeLibrary, ProfileInfo, VpnStatus } from '../vpn/VpnFiles';
import { AppSettingsCommand, NodeProbeCommand, SheetController } from '../model/SheetModels';
import { VpnRuntime } from '../model/VpnRuntime';
import { PlatformServices } from '../services/PlatformServices';
import { appsScroller, diagnosticsScroller, tunScroller } from '../ui/NavigationScrollers';
import {
  BACKGROUND,
  BODY_SIZE,
  DANGER,
  INK,
  LINE,
  MUTED,
  PAGE_BOTTOM_INSET,
  PAGE_PADDING,
  PAGE_TOP_PADDING,
  PRIMARY,
  SUPPORT_SIZE,
  SURFACE_2,
  WIDE_CONTENT_MAX_WIDTH
} from '../ui/Theme';
import {
  displayPhase,
  formatBytes,
  latency,
  phaseColor,
  phaseLabel,
  selectedNode
} from '../ui/Format';
import { SettingRow } from '../components/SettingRow';
import { localizedText } from '../ui/LocalizedText';
import { DetailField, SectionHeading } from '../components/PagePatterns';
import { TermHelp } from '../components/TermHelp';

@Component
export struct TunPage {
  @Consume('appPageContentWidth') private pageContentWidth: number;
  @Consume('vpnSettings') settings: ModeLibrary;
  @Consume('vpnStatus') status: VpnStatus;
  @Consume('vpnFamily') family: number;
  @Consume('vpnRuntime') runtime: VpnRuntime;
  @Consume('sheetController') sheets: SheetController;
  @State mtu: string = '';
  @State mixedPort: string = '0';
  @State saving: boolean = false;

  aboutToAppear(): void {
    this.mtu = this.settings.mtu.toString();
    this.mixedPort = (this.settings.mixedPort ?? 0).toString();
  }

  private async saveMixedPort(): Promise<void> {
    const error = await this.runtime.action('mixedPort', this.mixedPort);
    this.sheets.openMessage('本地代理', error || '已保存，下次连接时生效');
  }

  private stackLabel(): string {
    switch (this.settings.tunStack ?? 'gvisor') {
      case 'system':
        return 'system';
      case 'mixed':
        return 'mixed';
      default:
        return 'gvisor';
    }
  }

  private saveStack(stack: string): void {
    this.runtime.action('tunStack', stack).then((error: string) => {
      if (error.length > 0) {
        this.sheets.openMessage('TUN', error);
      }
    });
  }

  private save(): void {
    const value = Number(this.mtu);
    if (!Number.isInteger(value) || value < 1280 || value > 1500) {
      this.sheets.openMessage('TUN', 'MTU 请输入 1280 至 1500 的整数');
      return;
    }
    this.saving = true;
    this.runtime.action('mtu', this.mtu).then((error: string) => {
      this.saving = false;
      if (error.length > 0) {
        this.sheets.openMessage('TUN', error);
      }
    });
  }

  build() {
    Scroll(tunScroller) {
      Row() {
        Column({ space: 12 }) {
          SettingRow({
            label: $r('app.string.network_access'),
            detail: '系统 VPN',
            showChevron: false,
            onRowClick: (): void => {}
          })
          SettingRow({
            label: $r('app.string.network_scope'),
            detail: this.family === 1 ? 'IPv4 TCP / UDP' : 'IPv4 和 IPv6 TCP / UDP',
            showChevron: false,
            onRowClick: (): void => {}
          })
          Row() {
            Text($r('app.string.network_stack')).fontSize(15).fontColor(INK).layoutWeight(1)
            TermHelp({ title: $r('app.string.network_stack'), explanation: $r('app.string.network_stack_help') })
            Select([{ value: 'gvisor' }, { value: 'system' }, { value: 'mixed' }])
              .selected(this.stackLabel() === 'system' ? 1 : (this.stackLabel() === 'mixed' ? 2 : 0))
              .value(this.stackLabel())
              .onSelect((index: number) => {
                const stacks: string[] = ['gvisor', 'system', 'mixed'];
                this.saveStack(stacks[index]);
              })
          }
          .width('100%')
          .height(52)
          .border({ width: { bottom: 1 }, color: LINE })

          Row() {
            Text('MTU').fontSize(13).fontColor(INK).layoutWeight(1)
            TermHelp({ title: 'MTU', explanation: $r('app.string.network_mtu_help') })
          }
          .width('100%')
          TextInput({ text: this.mtu, placeholder: '1280 - 1500' })
            .type(InputType.Number)
            .height(48)
            .fontSize(15)
            .fontColor(INK)
            .backgroundColor(SURFACE_2)
            .borderRadius(12)
            .padding({ left: 12, right: 12 })
            .onChange((value: string) => {
              this.mtu = value;
            })

          Button({ type: ButtonType.Normal }) {
            if (this.saving) {
              LoadingProgress().width(22).height(22).color(Color.White)
            } else {
              Text($r('app.string.network_mtu_save')).fontSize(15).fontColor(Color.White)
            }
          }
          .width('100%')
          .height(48)
          .borderRadius(14)
          .backgroundColor(PRIMARY)
          .enabled(!this.saving)
          .onClick(() => {
            this.save();
          })

          Text($r('app.string.network_next_session')).fontSize(12).fontColor(MUTED).width('100%')

          Text($r('app.string.network_local_proxy')).fontSize(17).fontWeight(FontWeight.Medium).fontColor(INK).width('100%').margin({ top: 14 })
          Text($r('app.string.network_mixed_port_hint'))
            .fontSize(13).fontColor(MUTED).width('100%')
          if (this.status.phase === 'connected') {
            Text((this.status.mixedPort ?? 0) > 0 ? `正在监听 127.0.0.1:${this.status.mixedPort}` : '当前会话未开启监听')
              .fontSize(13).fontColor(MUTED).width('100%')
          }
          Row({ space: 8 }) {
            TextInput({ text: this.mixedPort, placeholder: '7890' }).type(InputType.Number)
              .layoutWeight(1).backgroundColor(SURFACE_2).onChange((value: string) => { this.mixedPort = value; })
            Button($r('app.string.network_port_save')).backgroundColor(PRIMARY).onClick(() => this.saveMixedPort())
          }.width('100%')
        }
        .width('100%')
        .constraintSize({ maxWidth: this.pageContentWidth })
        .padding({
          left: PAGE_PADDING,
          right: PAGE_PADDING,
          top: PAGE_TOP_PADDING,
          bottom: PAGE_BOTTOM_INSET
        })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(BACKGROUND)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }
}

@Component
export struct AppSplitPage {
  @Consume('appPageContentWidth') private pageContentWidth: number;
  @Consume('vpnSettings') settings: ModeLibrary;
  @Consume('vpnFamily') family: number;
  @Consume('vpnRuntime') runtime: VpnRuntime;
  @Consume('sheetController') sheets: SheetController;
  @State fallback: string = 'relay';
  @State apps: AppRule[] = [];
  @State bundle: string = '';
  @State route: string = 'direct';
  @State saving: boolean = false;

  aboutToAppear(): void {
    this.fallback = this.settings.appDefault;
    this.apps = this.settings.apps;
  }

  private save(nextFallback: string, nextApps: AppRule[]): void {
    if (this.saving) {
      return;
    }
    const previousFallback = this.fallback;
    const previousApps = this.apps;
    this.fallback = nextFallback;
    this.apps = nextApps;
    const command: AppSettingsCommand = { fallback: nextFallback, apps: nextApps };
    this.saving = true;
    this.runtime.action('apps', JSON.stringify(command)).then((error: string) => {
      this.saving = false;
      if (error.length > 0) {
        this.fallback = previousFallback;
        this.apps = previousApps;
        this.sheets.openMessage('应用分流', error);
      }
    });
  }

  private addRule(): void {
    const bundle = this.bundle.trim();
    if (bundle.length === 0) {
      this.sheets.openMessage('应用分流', '请输入应用包名');
      return;
    }
    if (bundle.length > 255 || !new RegExp('^[a-zA-Z0-9_]+(\\.[a-zA-Z0-9_]+)+$').test(bundle)) {
      this.sheets.openMessage('应用分流', '应用包名格式无效');
      return;
    }
    const next = this.apps.slice();
    const rule: AppRule = { bundle: bundle, route: this.route };
    const existing = next.findIndex((app: AppRule) => app.bundle === bundle);
    if (existing >= 0) {
      next[existing] = rule;
    } else {
      if (next.length >= 256) {
        this.sheets.openMessage('应用分流', '最多添加 256 条应用规则');
        return;
      }
      next.push(rule);
    }
    this.bundle = '';
    this.save(this.fallback, next);
  }

  private removeRule(index: number): void {
    const next = this.apps.filter((_app: AppRule, item: number) => item !== index);
    this.save(this.fallback, next);
  }

  build() {
    Scroll(appsScroller) {
      Row() {
        Column({ space: 10 }) {
          Row() {
            Text($r('app.string.network_default_policy')).fontSize(14).fontColor(INK).layoutWeight(1)
            Select([{ value: '使用节点' }, { value: '直连' }])
              .selected(this.fallback === 'relay' ? 0 : 1)
              .value(this.fallback === 'relay' ? '使用节点' : '直连')
              .onSelect((index: number) => {
                this.save(index === 0 ? 'relay' : 'direct', this.apps);
              })
          }
          .width('100%')
          .height(52)
          .border({ width: { bottom: 1 }, color: LINE })

          Text(this.family === 1 ?
            '分流应用的 IPv4 流量走节点，原生 IPv6 直连。' :
            '应用规则在代理的规则模式下生效。配置在下次连接时应用。')
            .fontSize(12)
            .fontColor(MUTED)
            .lineHeight(20)
            .width('100%')

          ForEach(this.apps, (app: AppRule, index: number) => {
            Row({ space: 12 }) {
              Column({ space: 3 }) {
                Text(app.bundle).fontSize(14).fontColor(INK).maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(app.route === 'relay' ? '使用节点' : '直连').fontSize(12).fontColor(MUTED)
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
              Button($r('app.string.action_remove'))
                .height(36)
                .fontSize(12)
                .fontColor(DANGER)
                .backgroundColor(Color.Transparent)
                .onClick(() => {
                  this.removeRule(index);
                })
            }
            .width('100%')
            .height(56)
            .border({ width: { bottom: 1 }, color: LINE })
          }, (app: AppRule) => app.bundle)

          Text($r('app.string.network_package_name')).fontSize(12).fontColor(MUTED).width('100%').margin({ top: 8 })
          TextInput({ text: this.bundle, placeholder: 'com.example.app' })
            .height(48)
            .fontSize(14)
            .fontColor(INK)
            .backgroundColor(SURFACE_2)
            .borderRadius(12)
            .padding({ left: 12, right: 12 })
            .onChange((value: string) => {
              this.bundle = value;
            })

          Row() {
            Text($r('app.string.network_app_policy')).fontSize(14).fontColor(INK).layoutWeight(1)
            Select([{ value: '直连' }, { value: '使用节点' }])
              .selected(this.route === 'direct' ? 0 : 1)
              .value(this.route === 'direct' ? '直连' : '使用节点')
              .onSelect((index: number) => {
                this.route = index === 0 ? 'direct' : 'relay';
              })
          }
          .width('100%')
          .height(52)

          Button({ type: ButtonType.Normal }) {
            if (this.saving) {
              LoadingProgress().width(22).height(22).color(Color.White)
            } else {
              Text($r('app.string.network_save_app_rule')).fontSize(15).fontColor(Color.White)
            }
          }
          .width('100%')
          .height(48)
          .borderRadius(14)
          .backgroundColor(PRIMARY)
          .enabled(!this.saving)
          .onClick(() => {
            this.addRule();
          })
        }
        .width('100%')
        .constraintSize({ maxWidth: this.pageContentWidth })
        .padding({
          left: PAGE_PADDING,
          right: PAGE_PADDING,
          top: PAGE_TOP_PADDING,
          bottom: PAGE_BOTTOM_INSET
        })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(BACKGROUND)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }
}

@Component
export struct DiagnosticsPage {
  @Consume('vpnSettings') settings: ModeLibrary;
  @Consume('vpnStatus') status: VpnStatus;
  @Consume('vpnActiveProfile') activeProfile: ProfileInfo | undefined;
  @Consume('vpnDelays') delays: Record<string, number>;
  @Consume('vpnVerification') verification: string;
  @Consume('vpnRouteCheck') routeCheck: string;
  @Consume('vpnRuntime') runtime: VpnRuntime;
  @Consume('sheetController') sheets: SheetController;
  @State checking: boolean = false;

  private currentLatency(): string {
    const profile = this.activeProfile;
    if (profile === undefined) {
      return '—';
    }
    return latency(this.delays, profile.id, selectedNode(profile));
  }

  private nativeIpv6(): string {
    const value = this.delays[':ipv6'];
    return value === undefined ? '待检测' : (value > 0 ? value + ' ms' : '未通过');
  }

  private diagnosticProbe(kind: string): void {
    const profile = this.activeProfile;
    if (profile === undefined) {
      return;
    }
    const command: NodeProbeCommand = { id: profile.id, index: profile.selected, text: kind };
    this.runtime.action('probe', JSON.stringify(command)).then((error: string) => {
      if (error.length > 0) {
        this.sheets.openMessage('网络诊断', error);
      }
    });
  }

  private checkRoute(): void {
    if (this.checking) {
      return;
    }
    this.checking = true;
    this.runtime.action('routeCheck').then((error: string) => {
      this.checking = false;
      if (error.length > 0) {
        this.sheets.openMessage('网络诊断', error);
      }
    });
  }

  private probeNative(): void {
    const command: NodeProbeCommand = { id: '', index: -1, text: '' };
    this.runtime.action('probe', JSON.stringify(command)).then((error: string) => {
      if (error.length > 0) {
        this.sheets.openMessage('网络诊断', error);
      }
    });
  }

  private share(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (context === undefined) {
      return;
    }
    const text = 'VelaLink · 诊断摘要\n' + localizedText(this.getUIContext(), phaseLabel(this.status, this.verification)) +
      '\n本次流量 ' + formatBytes(this.status.total);
    PlatformServices.share(context, 'VelaLink 诊断摘要', text).then((error: string) => {
      if (error.length > 0) {
        this.sheets.openMessage('分享', error);
      }
    });
  }

  @Builder
  connectivity() {
    Column() {
      SectionHeading({ title: $r('app.string.diagnostics_connectivity') })
      DetailField({ label: $r('app.string.network_vpn_status'), value: phaseLabel(this.status, this.verification) })
      DetailField({ label: $r('app.string.network_outbound_verification'),
        value: this.status.verificationMessage || '—', stacked: true })
      DetailField({ label: $r('app.string.diagnostics_forwarding'), value: this.routeCheck || '—',
        stacked: this.routeCheck.length > 0, divider: false })
      if (this.status.phase === 'connected') {
        Button(this.checking ? $r('app.string.diagnostics_testing') : $r('app.string.network_test_vpn'))
          .constraintSize({ minHeight: 44 }).fontSize(14).fontWeight(FontWeight.Medium)
          .fontColor(Color.White).backgroundColor(PRIMARY).enabled(!this.checking)
          .margin({ top: 8 }).onClick(() => { this.checkRoute(); })
      }
    }
    .width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  networkInfo() {
    Column() {
      SectionHeading({ title: $r('app.string.diagnostics_network') })
      DetailField({ label: $r('app.string.config_current_node'), value: selectedNode(this.activeProfile) || '—' })
      DetailField({ label: $r('app.string.config_reference_latency'), value: this.currentLatency() })
      DetailField({ label: $r('app.string.network_stack'), value: this.settings.tunStack ?? 'gvisor' })
      DetailField({ label: $r('app.string.diagnostics_dns_mode'),
        value: this.settings.profileNetwork ? $r('app.string.diagnostics_dns_profile') :
          this.settings.dnsMode ?? 'redir-host', divider: false })
    }
    .width('100%')
  }

  @Builder
  addressTests() {
    Column() {
      SectionHeading({ title: $r('app.string.diagnostics_address_tests') })
      SettingRow({ label: $r('app.string.network_test_native_ipv6'), detail: this.nativeIpv6(),
        symbol: $r('sys.symbol.wifi'), onRowClick: () => { this.probeNative(); } })
      if (this.activeProfile !== undefined) {
        SettingRow({ label: $r('app.string.network_server_ipv4'),
          detail: latency(this.delays, this.activeProfile.id, selectedNode(this.activeProfile), 'ipv4'),
          onRowClick: () => { this.diagnosticProbe('ipv4'); } })
        SettingRow({ label: $r('app.string.network_server_ipv6'),
          detail: latency(this.delays, this.activeProfile.id, selectedNode(this.activeProfile), 'ipv6'),
          onRowClick: () => { this.diagnosticProbe('ipv6'); } })
        SettingRow({ label: $r('app.string.network_server_ipv6_entry'),
          detail: latency(this.delays, this.activeProfile.id, selectedNode(this.activeProfile), 'entry'),
          showDivider: false, onRowClick: () => { this.diagnosticProbe('entry'); } })
      }
    }
    .width('100%')
  }

  build() {
    Scroll(diagnosticsScroller) {
      Column({ space: 20 }) {
        Row({ space: 9 }) {
          SymbolGlyph($r('sys.symbol.performance')).fontSize(20).fontColor([phaseColor(displayPhase(this.status, this.verification))])
          Text(phaseLabel(this.status, this.verification)).fontSize(BODY_SIZE).fontWeight(FontWeight.Medium)
            .fontColor(phaseColor(displayPhase(this.status, this.verification))).layoutWeight(1)
        }
        .width('100%').padding(13).backgroundColor(SURFACE_2).borderRadius(12)

        GridRow({ columns: 2, gutter: { x: 24, y: 18 },
          breakpoints: { reference: BreakpointsReference.ComponentSize, value: ['600vp'] } }) {
          GridCol({ span: { xs: 2, sm: 1 } }) {
            this.connectivity()
          }
          GridCol({ span: { xs: 2, sm: 1 } }) {
            this.networkInfo()
          }
        }
        .width('100%')
        this.addressTests()
        Button($r('app.string.app_share_diagnostics')).constraintSize({ minHeight: 44 }).fontSize(14)
          .fontColor(PRIMARY).backgroundColor(SURFACE_2).onClick(() => { this.share(); })
      }
      .width('100%').constraintSize({ maxWidth: WIDE_CONTENT_MAX_WIDTH }).alignItems(HorizontalAlign.Start)
      .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: PAGE_TOP_PADDING, bottom: PAGE_BOTTOM_INSET })
    }
    .width('100%').height('100%').backgroundColor(BACKGROUND).align(Alignment.Top).scrollBar(BarState.Auto)
  }
}
