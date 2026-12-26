import { ProfileInfo, VpnStatus } from '../vpn/VpnFiles';
import { SheetController } from '../model/SheetModels';
import { TrafficSample, VpnRuntime } from '../model/VpnRuntime';
import { NODE_MODE_SELECT, NodeRoute, ProfileRoute, ROUTE_APPS, ROUTE_GROUPS, ROUTE_IMPORT, ROUTE_NODES,
  ROUTE_PROFILE, ROUTE_USAGE } from '../model/RouteParams';
import { homeScroller } from '../ui/NavigationScrollers';
import { EmptyState, SectionHeading } from '../components/PagePatterns';
import { emptySharedProfile, SharedProfile } from '../services/PlatformServices';
import {
  BACKGROUND,
  BOTTOM_CONTENT_INSET,
  CARD_RADIUS,
  COLUMN_GUTTER,
  DANGER,
  INK,
  LINE,
  MUTED,
  PAGE_MAX_WIDTH,
  PAGE_PADDING,
  PAGE_TOP_PADDING,
  PHASE_UNVERIFIED,
  PRIMARY,
  SURFACE,
  SURFACE_2,
  WIDE_CONTENT_MAX_WIDTH
} from '../ui/Theme';
import {
  byteDisplay,
  displayPhase,
  formatBytes,
  isActive,
  latency,
  phaseColor,
  phaseDescription,
  phaseLabel,
  profileSeed,
  selectedNode
} from '../ui/Format';
import { FluidCanvas, FluidFeedback } from '../components/FluidCanvas';
import { ProfileCard } from '../components/ProfileCard';
import { TrafficPanel } from '../components/TrafficPanel';
import { ExitIpCard } from '../components/ExitIpCard';

@Component
export struct HomePage {
  @Prop active: boolean = false;
  @Prop twoColumns: boolean = false;
  @Prop shortWindow: boolean = false;
  @Prop bottomInset: number = BOTTOM_CONTENT_INSET;
  @Consume('vpnStatus') status: VpnStatus;
  @Consume('vpnProfiles') profiles: ProfileInfo[];
  @Consume('vpnActiveProfile') activeProfile: ProfileInfo | undefined;
  @Consume('vpnFamily') family: number;
  @Consume('vpnPolicy') policy: number;
  @Consume('vpnDelays') delays: Record<string, number>;
  @Consume('vpnRuntime') runtime: VpnRuntime;
  @Consume('vpnSamples') samples: TrafficSample[];
  @Consume('vpnBusy') busy: string;
  @Consume('vpnPending') pending: boolean;
  @Consume('appForeground') foreground: boolean;
  @Consume('sheetController') sheets: SheetController;
  @Consume('appStack') stack: NavPathStack;
  @Consume('importValue') importValue: string;
  @Consume('importError') importError: string;
  @Consume('importSharedFile') importSharedFile: SharedProfile;
  @State private animationIntent: string = '';
  private fluidFeedback: FluidFeedback = new FluidFeedback();
  private animationOrigin: string = '';
  private feedbackSequence: number = 0;

  private phase(): string {
    return displayPhase(this.status, this.status.verification ?? '');
  }

  private fluidPhase(): string {
    if (this.animationIntent && this.status.phase === this.animationOrigin) {
      return this.animationIntent;
    }
    return this.phase();
  }

  private statusText(): ResourceStr {
    if (this.preflighting()) {
      return $r('app.string.status_preflight');
    }
    if (this.status.message.length > 0) {
      return this.status.message;
    }
    const phase = this.phase();
    if (phase === 'unverified' && this.status.verificationMessage) {
      return this.status.verificationMessage;
    }
    const description = phaseDescription(phase);
    if (description !== '') {
      return description;
    }
    if (this.status.phase === 'connected') {
      return this.status.node;
    }
    if (isActive(this.status)) {
      return '系统 VPN';
    }
    const profile = this.activeProfile;
    if (profile !== undefined) {
      return selectedNode(profile);
    }
    return this.policy === 2 && this.family === 0 ? $r('app.string.home_direct_vpn') : $r('app.string.home_choose_profile');
  }

  private connectLabel(): ResourceStr {
    if (this.animationIntent === 'stopping') {
      return $r('app.string.status_stopping');
    }
    if (this.preflighting()) {
      return $r('app.string.action_cancel_connection');
    }
    if (this.status.phase === 'failed' && this.status.needsStop === true) {
      return this.phase() === 'stopFailed' ? $r('app.string.action_retry_stop') : $r('app.string.action_stop_vpn');
    }
    switch (this.status.phase) {
      case 'starting':
        return $r('app.string.action_cancel_connection');
      case 'connected':
        return $r('app.string.action_disconnect');
      case 'stopping':
        return $r('app.string.status_stopping');
      case 'failed':
        return $r('app.string.action_retry');
      default:
        return $r('app.string.action_connect');
    }
  }

  private connectDisabled(): boolean {
    return this.animationIntent === 'stopping' || (!this.preflighting() &&
      (this.pending || this.status.phase === 'stopping'));
  }

  private preflighting(): boolean {
    return this.pending && !isActive(this.status) && !this.status.needsStop;
  }

  private connectColor(): ResourceColor {
    return this.status.phase === 'failed' ? DANGER : INK;
  }

  private openImport(): void {
    this.importValue = '';
    this.importError = '';
    this.importSharedFile = emptySharedProfile();
    this.stack.pushPath(new NavPathInfo(ROUTE_IMPORT, null), true);
  }

  private onConnect(): void {
    if (this.connectDisabled()) {
      return;
    }
    if (this.preflighting()) {
      this.withFluidFeedback('stopping', async (): Promise<string> => {
        await this.runtime.disconnect();
        return '';
      }, '无法取消本次连接');
      return;
    }
    const profile = this.activeProfile;
    const stopping = isActive(this.status) || this.status.needsStop === true;
    if (!stopping && profile === undefined && !(this.family === 0 && this.policy === 2)) {
      this.openImport();
      return;
    }
    this.withFluidFeedback(stopping ? 'stopping' : 'starting', () => this.runtime.toggle());
  }

  private async verify(): Promise<void> {
    if (this.animationIntent.length > 0 || this.busy.length > 0 || this.pending) {
      return;
    }
    const error = await this.runtime.action('verify');
    if (error.length > 0) {
      this.sheets.openMessage('操作提示', error);
    }
  }

  private async withFluidFeedback(phase: string, action: () => Promise<string>, failure: string = '无法完成操作，请重试'):
    Promise<void> {
    const sequence = ++this.feedbackSequence;
    this.animationOrigin = this.status.phase;
    this.animationIntent = phase;
    this.fluidFeedback.show(phase);
    let error = '';
    try {
      error = await action();
    } catch {
      error = failure;
    }
    if (sequence === this.feedbackSequence) {
      this.animationIntent = '';
      if (error.length > 0) {
        this.sheets.openMessage('操作提示', error);
      }
    }
  }

  private openNodes(): void {
    const profile = this.activeProfile;
    if (profile === undefined) {
      this.openImport();
      return;
    }
    const params: NodeRoute = { id: profile.id, mode: NODE_MODE_SELECT };
    const route = (profile.groups?.length ?? 0) > 0 ? ROUTE_GROUPS : ROUTE_NODES;
    this.stack.pushPath(new NavPathInfo(route, params), true);
  }

  private openProfile(profile: ProfileInfo): void {
    const index = this.profiles.findIndex((item: ProfileInfo) => item.id === profile.id);
    if (index >= 0) {
      const route: ProfileRoute = { id: profile.id, index: index };
      this.stack.pushPath(new NavPathInfo(ROUTE_PROFILE, route), true);
    }
  }

  private policyLabel(): ResourceStr {
    if (this.family === 1) {
      return $r('app.string.title_apps');
    }
    switch (this.policy) {
      case 1:
        return $r('app.string.policy_global');
      case 2:
        return $r('app.string.policy_direct');
      default:
        return $r('app.string.policy_rule');
    }
  }

  private openPolicy(): void {
    if (this.family === 1) {
      this.stack.pushPath(new NavPathInfo(ROUTE_APPS, null), true);
      return;
    }
    this.sheets.openPolicy(this.policy);
  }

  private nodeName(): ResourceStr {
    if (this.status.node.length > 0 && isActive(this.status)) {
      return this.status.node;
    }
    const node = selectedNode(this.activeProfile);
    return node.length > 0 ? node : $r('app.string.status_unselected');
  }

  private profileTitle(): ResourceStr {
    const profile = this.activeProfile;
    return profile !== undefined ? profile.title : $r('app.string.title_import');
  }

  private nodeLatency(): string {
    const profile = this.activeProfile;
    if (profile === undefined) {
      return '—';
    }
    return latency(this.delays, profile.id, isActive(this.status) && this.status.node.length > 0 ?
      this.status.node : selectedNode(profile));
  }

  @Builder
  connectionControls() {
    FluidCanvas({
      phase: this.fluidPhase(),
      active: this.active && this.foreground,
      feedback: this.fluidFeedback,
      compact: this.shortWindow
    })
      .width('100%')
      .constraintSize({ maxWidth: this.shortWindow ? 195 : PAGE_MAX_WIDTH })

    Column({ space: 6 }) {
      Text(phaseLabel(this.status, this.status.verification ?? ''))
        .fontSize(this.shortWindow ? 26 : 32)
        .fontWeight(FontWeight.Bold)
        .fontColor(phaseColor(this.phase()))
        .textAlign(TextAlign.Center)
      Text(this.statusText())
        .fontSize(12)
        .fontColor(MUTED)
        .textAlign(TextAlign.Center)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Button(this.connectLabel())
        .height(44)
        .padding({ left: 36, right: 36 })
        .borderRadius(22)
        .backgroundColor(SURFACE_2)
        .fontColor(this.connectColor())
        .fontSize(14)
        .margin({ top: this.shortWindow ? 6 : 12 })
        .enabled(!this.connectDisabled())
        .onClick(() => {
          this.onConnect();
        })
      if (this.phase() === 'unverified') {
        Button($r('app.string.action_verify_again'))
          .height(44)
          .fontSize(12)
          .fontColor(PHASE_UNVERIFIED)
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.verify();
          })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .margin({ top: 8 })
  }

  @Builder
  speed() {
    Row() {
      Column({ space: 6 }) {
        Text($r('app.string.data_download_speed')).fontSize(12).fontColor(MUTED)
        Row({ space: 4 }) {
          Text(byteDisplay(this.status.down).amount).fontSize(29).fontWeight(FontWeight.Medium).fontColor(INK).letterSpacing(-1)
          Text(byteDisplay(this.status.down).unit + '/s').fontSize(11).fontColor(MUTED).margin({ bottom: 4 })
        }
        .alignItems(VerticalAlign.Bottom)
      }
      .alignItems(HorizontalAlign.Start)

      Blank()

      Column({ space: 6 }) {
        Text($r('app.string.data_upload_speed')).fontSize(12).fontColor(MUTED)
        Row({ space: 4 }) {
          Text(byteDisplay(this.status.up).amount).fontSize(29).fontWeight(FontWeight.Medium).fontColor(INK).letterSpacing(-1)
          Text(byteDisplay(this.status.up).unit + '/s').fontSize(11).fontColor(MUTED).margin({ bottom: 4 })
        }
        .alignItems(VerticalAlign.Bottom)
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .margin({ top: 28, bottom: 16 })
  }

  @Builder
  activity() {
    Row({ space: 12 }) {
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph($r('sys.symbol.compass')).fontSize(22).fontColor([PRIMARY])
      }
      .width(40)
      .height(40)
      .borderRadius(20)
      .backgroundColor(SURFACE_2)

      Column({ space: 3 }) {
        Text($r('app.string.config_current_node')).fontSize(11).fontColor(MUTED)
        Text(this.nodeName())
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(INK)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.profileTitle()).fontSize(11).fontColor(MUTED).maxLines(1)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(this.nodeLatency()).fontSize(11).fontColor(MUTED)
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(17).fontColor([MUTED])
    }
    .width('100%')
    .padding({ top: 13, bottom: 13 })
    .border({ width: { bottom: 1 }, color: LINE })
    .onClick(() => {
      this.openNodes();
    })

    this.policyControl()
    if (!this.twoColumns && (this.status.phase === 'connected' || this.status.total > 0)) {
      Row() {
        Text($r('app.string.data_session_traffic')).fontSize(13).fontColor(MUTED)
        Blank()
        Text(formatBytes(this.status.total)).fontSize(13).fontColor(INK)
      }
      .width('100%')
      .height(42)
    }
  }

  @Builder
  policyControl() {
    Row({ space: 12 }) {
      SymbolGlyph($r('sys.symbol.slider_horizontal_2')).fontSize(22).fontColor([MUTED])
      Text(this.policyLabel()).fontSize(14).fontWeight(FontWeight.Medium).fontColor(INK)
      Blank()
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(17).fontColor([MUTED])
    }
    .width('100%').height(52).focusable(true)
    .onClick(() => { this.openPolicy(); })
  }

  @Builder
  profileAndTraffic() {
    Column({ space: 20 }) {
      Column({ space: 8 }) {
        SectionHeading({ title: $r('app.string.config_current') })
        if (this.activeProfile !== undefined) {
          ProfileCard({
            profile: this.activeProfile,
            seed: profileSeed(this.activeProfile, this.profiles),
            front: true,
            onOpen: (profile: ProfileInfo): void => this.openProfile(profile)
          })
        } else {
          EmptyState({ artwork: $r('app.media.empty_profiles'), title: $r('app.string.config_no_profiles'),
            detail: $r('app.string.config_add_to_show_nodes'), action: $r('app.string.title_import'),
            onAction: () => this.openImport() })
        }
      }
      .width('100%')

      Column({ space: 8 }) {
        TrafficPanel({ samples: this.samples, total: this.status.total, keepChartVisible: true, detailed: true,
          activeConnections: this.status.count ?? 0,
          onTitleClick: () => { this.stack.pushPath(new NavPathInfo(ROUTE_USAGE, null), true); } })
      }
        .width('100%').alignItems(HorizontalAlign.Start)
        .padding(18)
        .backgroundColor(SURFACE)
        .borderRadius(CARD_RADIUS)
    }
    .width('100%')
  }

  @Builder
  wideHome() {
    Row() {
      Column({ space: 8 }) {
        Row() {
          Blank()
          Button(this.family === 0 ? $r('app.string.mode_proxy') : $r('app.string.mode_ipv6'))
            .constraintSize({ minHeight: 44 }).fontSize(14).fontWeight(FontWeight.Medium)
            .fontColor(INK).backgroundColor(SURFACE_2)
            .onClick(() => { this.sheets.openMode(this.family); })
        }
        .width('100%')
        Column() {
          this.connectionControls()
          this.speed()
          this.activity()
          ExitIpCard({ active: this.active && this.foreground }).margin({ top: 16 })
        }
        .width('100%').constraintSize({ maxWidth: PAGE_MAX_WIDTH - 2 * PAGE_PADDING })
      }
      .layoutWeight(5).padding({ right: COLUMN_GUTTER, top: PAGE_TOP_PADDING })

      Column() { this.profileAndTraffic() }
        .layoutWeight(6).alignSelf(ItemAlign.Stretch)
        .padding({ left: COLUMN_GUTTER, top: PAGE_TOP_PADDING })
        .border({ width: { left: 1 }, color: LINE })
    }
    .width('100%').alignItems(VerticalAlign.Top)
  }

  build() {
    Scroll(homeScroller) {
      Row() {
        Column() {
          if (this.twoColumns) {
            this.wideHome()
          } else {
            this.connectionControls()
            this.speed()
            this.activity()
            ExitIpCard({ active: this.active && this.foreground }).margin({ top: 16 })
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: this.twoColumns ? WIDE_CONTENT_MAX_WIDTH : PAGE_MAX_WIDTH })
        .padding({
          left: PAGE_PADDING,
          right: PAGE_PADDING,
          top: PAGE_TOP_PADDING,
          bottom: this.bottomInset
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
    .scrollBar(this.twoColumns ? BarState.Auto : BarState.Off)
  }
}
