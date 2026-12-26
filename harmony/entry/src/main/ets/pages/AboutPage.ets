import { bundleManager, common } from '@kit.AbilityKit';
import { updateManager } from '@kit.AppGalleryKit';
import { util } from '@kit.ArkTS';
import { pasteboard } from '@kit.BasicServicesKit';
import { agreementContent } from '../components/AgreementContent';
import { DetailField, SectionHeading } from '../components/PagePatterns';
import { SettingRow } from '../components/SettingRow';
import { TermHelp } from '../components/TermHelp';
import { AppTypography, appTextWeight, DEFAULT_TYPOGRAPHY } from '../model/AppTypography';
import { SheetController } from '../model/SheetModels';
import { VpnRuntime } from '../model/VpnRuntime';
import { VpnStatus } from '../vpn/VpnFiles';
import { PlatformServices } from '../services/PlatformServices';
import { formatBytes, phaseLabel } from '../ui/Format';
import { localizedText } from '../ui/LocalizedText';
import { aboutScroller } from '../ui/NavigationScrollers';
import { BACKGROUND, BODY_SIZE, INK, LINE, MUTED, PAGE_BOTTOM_INSET, PAGE_PADDING, PAGE_TOP_PADDING,
  PRIMARY, SURFACE } from '../ui/Theme';

interface LicenseEntry {
  name: string;
  license: string;
  file: string;
}

const LICENSES: LicenseEntry[] = [
  { name: 'mihomo', license: 'GPL-3.0', file: 'licenses/mihomo-LICENSE.txt' },
  { name: 'SAP UI5 Web Components', license: 'Apache-2.0', file: 'licenses/SAP-UI5-LICENSE.txt' }
];
const UPDATE_CAPABILITY = 'SystemCapability.AppGalleryService.Distribution.Update';

@Component
export struct AboutPage {
  @Consume('appPageContentWidth') private pageContentWidth: number;
  @Consume('vpnStatus') private status: VpnStatus;
  @Consume('vpnVerification') private verification: string;
  @Consume('sheetController') private sheets: SheetController;
  @Consume('vpnRuntime') private runtime: VpnRuntime;
  @StorageProp('appTypography') private typography: AppTypography = DEFAULT_TYPOGRAPHY;
  @State private version: string = '—';
  @State private coreVersion: string = '—';
  @State private updateStatus: ResourceStr = $r('app.string.about_update_unchecked');
  @State private lastChecked: string = '';
  @State private checking: boolean = false;
  @State private updateAvailable: boolean = false;
  @State private openingUpdate: boolean = false;
  @State private sheetVisible: boolean = false;
  @State private panel: string = '';
  @State private diagnostics: string = '';
  @State private licenseName: string = '';
  @State private licenseText: ResourceStr = '';
  private readingLicense: number = 0;
  private visible: boolean = false;
  private storeDistribution: boolean = false;

  aboutToAppear(): void {
    this.visible = true;
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
      this.version = info.versionName + ' (' + info.versionCode + ')';
      const distribution = info.appInfo.appDistributionType;
      this.storeDistribution = ['app_gallery', 'internaltesting', 'crowdtesting'].includes(distribution);
    } catch {
      this.version = '—';
    }
    this.runtime.coreOperation('version').then((result) => {
      if (this.visible && result.version) {
        this.coreVersion = 'mihomo ' + result.version.replace(/^v/, '');
      }
    }).catch(() => {});
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.readingLicense++;
  }

  private host(): common.UIAbilityContext | undefined {
    return this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
  }

  private async checkUpdate(): Promise<void> {
    this.panel = 'update';
    this.sheetVisible = true;
    if (this.checking) {
      return;
    }
    this.updateAvailable = false;
    const context = this.host();
    if (context === undefined || !this.storeDistribution || !canIUse(UPDATE_CAPABILITY)) {
      this.updateStatus = $r('app.string.about_update_unavailable');
      return;
    }
    this.checking = true;
    this.updateStatus = $r('app.string.about_update_pending');
    try {
      const result = await updateManager.checkAppUpdate(context);
      this.updateAvailable = result.updateAvailable === updateManager.UpdateAvailableCode.LATER_VERSION_EXIST;
      this.updateStatus = this.updateAvailable ? $r('app.string.about_update_available') :
        $r('app.string.about_update_no_result');
      this.lastChecked = new Date().toLocaleString();
    } catch {
      this.updateStatus = $r('app.string.about_update_error');
    } finally {
      this.checking = false;
    }
  }

  private async openUpdate(): Promise<void> {
    const context = this.host();
    if (!this.updateAvailable || this.openingUpdate || context === undefined) {
      return;
    }
    this.openingUpdate = true;
    try {
      const result = await updateManager.showUpdateDialog(context);
      if (result === updateManager.ShowUpdateResultCode.SHOW_DIALOG_SUCCESS) {
        this.sheetVisible = false;
      } else {
        this.updateStatus = $r('app.string.about_update_open_error');
      }
    } catch {
      this.updateStatus = $r('app.string.about_update_open_error');
    } finally {
      this.openingUpdate = false;
    }
  }

  private versionText(): string {
    return 'VelaLink ' + this.version + '\nHarmonyOS · ' + this.coreVersion;
  }

  private async copyVersion(): Promise<void> {
    const ui = this.getUIContext();
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN,
        this.versionText()));
      ui.getPromptAction().showToast({ message: $r('app.string.about_copied') });
    } catch {
      this.sheets.openMessage(localizedText(ui, $r('app.string.about_copy_version')), this.versionText());
    }
  }

  private previewDiagnostics(): void {
    const ui = this.getUIContext();
    this.diagnostics = [localizedText(ui, $r('app.string.about_diagnostics')), this.versionText(),
      localizedText(ui, phaseLabel(this.status, this.verification)),
      localizedText(ui, $r('app.string.about_transfer')) + ' ' + formatBytes(this.status.total)].join('\n');
    this.panel = 'diagnostics';
    this.sheetVisible = true;
  }

  private async shareDiagnostics(): Promise<void> {
    const context = this.host();
    if (context === undefined) {
      return;
    }
    const ui = this.getUIContext();
    const error = await PlatformServices.share(context, localizedText(ui, $r('app.string.about_diagnostics')),
      this.diagnostics);
    if (error) {
      ui.getPromptAction().showToast({ message: error });
    } else {
      this.sheetVisible = false;
    }
  }

  private async readLicense(license: LicenseEntry): Promise<void> {
    const request = ++this.readingLicense;
    this.licenseName = license.name;
    this.licenseText = $r('app.string.about_license_loading');
    this.panel = 'license';
    try {
      const context = this.host();
      if (context === undefined) {
        throw new Error('License resource manager is unavailable');
      }
      const bytes = await context.resourceManager.getRawFileContent(license.file);
      if (request === this.readingLicense) {
        this.licenseText = util.TextDecoder.create('utf-8').decodeToString(bytes);
      }
    } catch {
      if (request === this.readingLicense) {
        this.licenseText = $r('app.string.about_license_error');
      }
    }
  }

  private panelTitle(): ResourceStr {
    switch (this.panel) {
      case 'update': return $r('app.string.about_update');
      case 'diagnostics': return $r('app.string.about_diagnostics');
      case 'agreement': return $r('app.string.agreement_title');
      case 'license': return this.licenseName;
      default: return $r('app.string.about_licenses');
    }
  }

  @Builder
  detailsSheet() {
    Scroll() {
      Column({ space: 12 }) {
        Text(this.panelTitle()).fontSize(20).fontWeight(appTextWeight(this.typography.weight, true))
          .fontColor(INK).width('100%')
        if (this.panel === 'update') {
          DetailField({ label: $r('app.string.about_app_version'), value: this.version })
          Text(this.updateStatus).fontSize(BODY_SIZE).fontWeight(appTextWeight(this.typography.weight))
            .fontColor(INK).width('100%')
          if (this.lastChecked) {
            DetailField({ label: $r('app.string.about_update_last'), value: this.lastChecked, divider: false })
          }
          if (this.updateAvailable) {
            Button($r('app.string.about_update_open')).width('100%').backgroundColor(PRIMARY)
              .enabled(!this.openingUpdate).onClick(() => { this.openUpdate(); })
          }
        } else if (this.panel === 'agreement') {
          agreementContent()
        } else if (this.panel === 'diagnostics') {
          Text(this.diagnostics).fontSize(BODY_SIZE).fontColor(INK).width('100%').copyOption(CopyOptions.LocalDevice)
          Button($r('app.string.action_share')).width('100%').backgroundColor(PRIMARY)
            .onClick(() => { this.shareDiagnostics(); })
        } else if (this.panel === 'license') {
          Button($r('app.string.about_licenses'), { type: ButtonType.Normal })
            .backgroundColor(Color.Transparent).fontColor(PRIMARY).onClick(() => { this.panel = 'licenses'; })
          Text(this.licenseText).fontSize(13).fontColor(INK).width('100%').copyOption(CopyOptions.LocalDevice)
        } else {
          ForEach(LICENSES, (license: LicenseEntry, index: number) => {
            SettingRow({ label: license.name, detail: license.license, showDivider: index < LICENSES.length - 1,
              onRowClick: () => { this.readLicense(license); } })
          }, (license: LicenseEntry) => license.file)
        }
      }
      .alignItems(HorizontalAlign.Start).width('100%').padding(22)
    }
    .width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Auto)
    .nestedScroll({ scrollForward: NestedScrollMode.SELF_ONLY, scrollBackward: NestedScrollMode.SELF_ONLY })
  }

  build() {
    Scroll(aboutScroller) {
      Row() {
        Column({ space: 16 }) {
          Column({ space: 5 }) {
            Image($r('app.media.app_icon')).width(68).height(68).borderRadius(17).accessibilityLevel('no')
            Text('VelaLink').fontSize(26).fontWeight(appTextWeight(this.typography.weight, true)).fontColor(INK)
            Text(this.version).fontSize(14).fontWeight(appTextWeight(this.typography.weight)).fontColor(MUTED)
              .accessibilityDescription($r('app.string.about_app_version'))
          }
          .width('100%').padding({ top: 8, bottom: 5 })
          Column() {
            SectionHeading({ title: $r('app.string.about_update') })
            Column() {
              SettingRow({ label: $r('app.string.about_update_check'), detail: this.updateStatus,
                showDivider: false, onRowClick: () => { this.checkUpdate(); } })
            }
            .width('100%').padding({ left: 14, right: 14 }).borderRadius(16)
            .border({ width: 1, color: LINE }).backgroundColor(SURFACE)
          }
          .width('100%')
          Column() {
            SectionHeading({ title: $r('app.string.about_info') })
            Column() {
              Row({ space: 8 }) {
                Text($r('app.string.app_network_core')).fontSize(BODY_SIZE)
                  .fontWeight(appTextWeight(this.typography.weight)).fontColor(INK).layoutWeight(1)
                TermHelp({ title: $r('app.string.app_network_core'), explanation: $r('app.string.about_core_help') })
                Text(this.coreVersion).fontSize(13).fontColor(MUTED).textAlign(TextAlign.End)
                  .constraintSize({ maxWidth: '45%' })
              }
              .width('100%').padding({ top: 8, bottom: 8 }).constraintSize({ minHeight: 46 })
              .border({ width: { bottom: 1 }, color: LINE })
              DetailField({ label: $r('app.string.about_os'), value: $r('app.string.about_os_value') })
              SettingRow({ label: $r('app.string.about_copy_version'),
                showDivider: false, onRowClick: () => { this.copyVersion(); } })
            }
            .width('100%').padding({ left: 14, right: 14 }).borderRadius(16)
            .border({ width: 1, color: LINE }).backgroundColor(SURFACE)
          }
          .width('100%')
          Column() {
            SectionHeading({ title: $r('app.string.about_help') })
            Column() {
              SettingRow({ label: $r('app.string.agreement_title'),
                onRowClick: () => { this.panel = 'agreement'; this.sheetVisible = true; } })
              SettingRow({ label: $r('app.string.app_share_diagnostics'),
                onRowClick: () => { this.previewDiagnostics(); } })
              SettingRow({ label: $r('app.string.about_licenses'), showDivider: false,
                onRowClick: () => { this.panel = 'licenses'; this.sheetVisible = true; } })
            }
            .width('100%').padding({ left: 14, right: 14 }).borderRadius(16)
            .border({ width: 1, color: LINE }).backgroundColor(SURFACE)
          }
          .width('100%')
        }
        .width('100%').constraintSize({ maxWidth: Math.min(this.pageContentWidth, 620) })
        .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: PAGE_TOP_PADDING, bottom: PAGE_BOTTOM_INSET })
      }
      .width('100%').justifyContent(FlexAlign.Center)
    }
    .width('100%').height('100%').backgroundColor(BACKGROUND).align(Alignment.Top)
    .bindSheet($$this.sheetVisible, this.detailsSheet(), {
      height: SheetSize.LARGE,
      preferType: this.pageContentWidth >= 600 ? SheetType.CENTER : SheetType.BOTTOM,
      showClose: true,
      backgroundColor: BACKGROUND,
      onDisappear: () => { this.readingLicense++; }
    })
  }
}
