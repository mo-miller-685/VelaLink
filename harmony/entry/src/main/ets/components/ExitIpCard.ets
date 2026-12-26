import { ExitAddress, ExitRisk, lookUpExitRisk, observeExitAddress } from '../services/ExitIp';
import { formatClock } from '../ui/Format';
import { INK, LINE, MUTED, PRIMARY, SUPPORT_SIZE, SURFACE_2 } from '../ui/Theme';
import { ProfileInfo, VpnStatus } from '../vpn/VpnFiles';

const AUTO_CHECK_MAX_AGE_MS = 120000;
const AUTO_CHECK_DELAY_MS = 300;
let checkModeDialogOpen: boolean = false;
let checkModeNoticeShown: boolean = false;

@Component
export struct ExitIpCard {
  @Prop @Watch('scheduleAutomaticCheck') active: boolean = false;
  @StorageProp('exitIpCheckMode') @Watch('scheduleAutomaticCheck') private checkMode: string = 'ask';
  @Consume('vpnStatus') @Watch('contextChanged') status: VpnStatus;
  @Consume('vpnFamily') @Watch('contextChanged') family: number;
  @Consume('vpnPolicy') @Watch('contextChanged') policy: number;
  @Consume('vpnActiveProfile') @Watch('profileChanged') profile: ProfileInfo | undefined;
  @State private result: ExitAddress | undefined = undefined;
  @State private risk: ExitRisk | undefined = undefined;
  @State private loading: boolean = false;
  @State private error: boolean = false;
  @State private checkedAt: number = 0;
  private mounted: boolean = false;
  private request: number = 0;
  private context: string = '';
  private profileContext: string = '';
  private lastAttemptAt: number = 0;
  private automaticCheck: number = -1;

  aboutToAppear(): void {
    this.mounted = true;
    this.profileChanged();
  }

  aboutToDisappear(): void {
    this.mounted = false;
    this.cancelAutomaticCheck();
    this.request++;
  }

  private lookupContext(): string {
    const profile = this.status.phase === 'connected' ? this.profileContext : '';
    return `${this.family}/${this.policy}/${this.status.phase}/${this.status.id}/${this.status.node}/${profile}`;
  }

  private profileChanged(): void {
    const profile = this.profile;
    this.profileContext = profile === undefined ? '' : JSON.stringify([profile.id, profile.selected, profile.groupSelections]);
    this.contextChanged();
  }

  private contextChanged(): void {
    const context = this.lookupContext();
    if (context === this.context) {
      return;
    }
    this.context = context;
    this.request++;
    this.result = undefined;
    this.risk = undefined;
    this.checkedAt = 0;
    this.lastAttemptAt = 0;
    this.loading = false;
    this.error = false;
    this.scheduleAutomaticCheck();
  }

  private canCheck(): boolean {
    return this.mounted && this.active && this.status.phase !== 'starting' && this.status.phase !== 'stopping';
  }

  private async chooseCheckMode(): Promise<void> {
    if (!this.mounted || !this.active || checkModeDialogOpen) {
      return;
    }
    checkModeDialogOpen = true;
    checkModeNoticeShown = true;
    const ui = this.getUIContext();
    try {
      const result = await ui.getPromptAction().showDialog({
        title: $r('app.string.exit_ip_auto_title'),
        message: $r('app.string.exit_ip_auto_message'),
        buttons: [
          { text: $r('app.string.exit_ip_auto_manual'), color: $r('app.color.ink') },
          { text: $r('app.string.exit_ip_auto_enable'), color: PRIMARY }
        ]
      });
      if (result.index === 0 || result.index === 1) {
        AppStorage.setOrCreate('exitIpCheckMode', result.index === 1 ? 'auto' : 'manual');
      }
    } catch {
      // A dismissed dialog leaves the existing choice in place.
    } finally {
      checkModeDialogOpen = false;
    }
  }

  private cancelAutomaticCheck(): void {
    if (this.automaticCheck >= 0) {
      clearTimeout(this.automaticCheck);
      this.automaticCheck = -1;
    }
  }

  private scheduleAutomaticCheck(): void {
    this.cancelAutomaticCheck();
    const needsNotice = this.checkMode === 'ask' && !checkModeNoticeShown;
    const due = this.checkMode === 'auto' && Date.now() - this.lastAttemptAt >= AUTO_CHECK_MAX_AGE_MS;
    if (!this.canCheck() || this.loading || (!needsNotice && !due)) {
      return;
    }
    this.automaticCheck = setTimeout(() => {
      this.automaticCheck = -1;
      if (this.checkMode === 'ask' && !checkModeNoticeShown && this.canCheck()) {
        this.chooseCheckMode();
      } else if (this.checkMode === 'auto') {
        this.check();
      }
    }, AUTO_CHECK_DELAY_MS);
  }

  private requestCheck(): void {
    if (this.checkMode === 'ask') {
      this.chooseCheckMode();
    } else {
      this.check();
    }
  }

  private async check(): Promise<void> {
    if (!this.canCheck() || this.loading) {
      return;
    }
    this.cancelAutomaticCheck();
    const current = ++this.request;
    this.lastAttemptAt = Date.now();
    this.loading = true;
    this.error = false;
    try {
      const result = await observeExitAddress();
      if (current !== this.request) {
        return;
      }
      this.risk = undefined;
      this.result = result;
      this.checkedAt = Date.now();
      if (!this.canCheck()) {
        this.lastAttemptAt = 0;
        return;
      }
      try {
        const risk = await lookUpExitRisk(result.address);
        if (current === this.request) {
          this.risk = risk;
        }
      } catch {
        // Keep the address and geolocation available if the separate risk lookup fails.
      }
    } catch {
      if (current === this.request) {
        this.error = true;
      }
    } finally {
      if (current === this.request) {
        this.loading = false;
      }
    }
  }

  private networkType(): ResourceStr {
    const type = this.risk?.networkType || this.result?.networkType;
    switch (type) {
      case 'IDC': return $r('app.string.exit_ip_datacenter');
      case 'DYN': return $r('app.string.exit_ip_residential');
      case 'MOB': return $r('app.string.exit_ip_mobile');
      case 'CDN': return 'CDN';
      case 'GTW': return $r('app.string.exit_ip_enterprise');
      default: return type || $r('app.string.exit_ip_unknown');
    }
  }

  private score(): ResourceStr {
    if (this.loading) {
      return $r('app.string.exit_ip_loading');
    }
    if (this.risk?.score === undefined) {
      return $r('app.string.exit_ip_unknown');
    }
    if (this.risk.evidence === 'none') {
      return $r('app.string.exit_ip_no_evidence');
    }
    if (this.risk.evidence === 'stale') {
      return $r('app.string.exit_ip_stale_evidence');
    }
    return this.risk.score + ' / 100';
  }

  private signalLabel(signal: string): ResourceStr {
    switch (signal) {
      case 'proxy': return $r('app.string.exit_ip_proxy');
      case 'vpn': return 'VPN';
      case 'hosting': return $r('app.string.exit_ip_datacenter');
      case 'mobile': return $r('app.string.exit_ip_mobile');
      case 'dialup_pool': return $r('app.string.exit_ip_dialup');
      case 'cloud_service': return $r('app.string.exit_ip_cloud');
      case 'cloud_phone': return $r('app.string.exit_ip_cloud_phone');
      case 'hijacked_proxy': return $r('app.string.exit_ip_hijacked');
      default: return signal;
    }
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 12 }) {
        Stack() {
          SymbolGlyph($r('sys.symbol.compass')).fontSize(20).fontColor([PRIMARY])
        }
        .width(40).height(40).borderRadius(20).backgroundColor(SURFACE_2).accessibilityLevel('no')
        Column({ space: 4 }) {
          Text($r('app.string.exit_ip_title')).fontSize(this.result === undefined ? 16 : 12)
            .fontColor(this.result === undefined ? INK : MUTED).fontWeight(FontWeight.Medium)
          if (this.result !== undefined) {
            Text(this.result.address).fontSize(16).fontWeight(FontWeight.Medium).fontColor(INK)
              .wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.LocalDevice)
          }
        }
        .layoutWeight(1).alignItems(HorizontalAlign.Start)
        Button({ type: ButtonType.Normal }) {
          if (this.loading) {
            LoadingProgress().width(20).height(20).color(PRIMARY)
          } else {
            Text(this.result ? $r('app.string.exit_ip_refresh') : $r('app.string.exit_ip_check'))
              .fontSize(SUPPORT_SIZE).fontColor(INK)
          }
        }
        .id('exit-ip-refresh')
        .constraintSize({ minWidth: 64, minHeight: 44 }).padding({ left: 12, right: 12 })
        .borderRadius(12).backgroundColor(SURFACE_2)
        .accessibilityText(this.loading ? $r('app.string.exit_ip_loading') :
          this.result ? $r('app.string.exit_ip_refresh') : $r('app.string.exit_ip_check'))
        .enabled(!this.loading && this.canCheck())
        .onClick(() => { this.requestCheck(); })
      }
      .width('100%')
      Text($r('app.string.exit_ip_description')).fontSize(SUPPORT_SIZE).fontColor(MUTED).width('100%')
      Button(this.checkMode === 'auto' ? $r('app.string.exit_ip_auto_active') : $r('app.string.exit_ip_auto_title'),
        { type: ButtonType.Normal }).fontSize(SUPPORT_SIZE).fontColor(INK).backgroundColor(SURFACE_2)
        .constraintSize({ minHeight: 44 }).borderRadius(12).onClick(() => { this.chooseCheckMode(); })
      if (this.result !== undefined) {
        if (this.result.location) {
          Text(this.result.location).fontSize(14).fontColor(INK).width('100%')
        }
        if (this.result.provider) {
          Text(this.result.provider).fontSize(SUPPORT_SIZE).fontColor(MUTED).width('100%')
        }
        Row({ space: 12 }) {
          Column({ space: 4 }) {
            Text($r('app.string.exit_ip_type')).fontSize(12).fontColor(MUTED)
            Text(this.networkType()).fontSize(14).fontWeight(FontWeight.Medium).fontColor(INK)
          }
          .layoutWeight(1).alignItems(HorizontalAlign.Start)
          Column({ space: 4 }) {
            Text($r('app.string.exit_ip_risk')).fontSize(12).fontColor(MUTED)
            Text(this.score()).fontSize(14).fontWeight(FontWeight.Medium).fontColor(INK)
          }
          .layoutWeight(1).alignItems(HorizontalAlign.Start)
        }
        .width('100%').alignItems(VerticalAlign.Top)
        if ((this.risk?.signals.length ?? 0) > 0) {
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.risk?.signals ?? [], (signal: string) => {
              Text(this.signalLabel(signal)).fontSize(SUPPORT_SIZE).fontColor(INK).backgroundColor(SURFACE_2)
                .borderRadius(12).padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .margin({ right: 5, bottom: 5 })
            }, (signal: string) => signal)
          }
          .width('100%')
        }
        Text($r('app.string.exit_ip_checked_at', formatClock(String(this.checkedAt))))
          .fontSize(11).fontColor(MUTED).width('100%')
      }
      if (this.error) {
        Text($r('app.string.exit_ip_error')).fontSize(SUPPORT_SIZE).fontColor(MUTED).width('100%')
      }
    }
    .width('100%').padding({ top: 12, bottom: 12 })
    .border({ width: { top: 1 }, color: LINE })
  }
}
