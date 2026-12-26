import { UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { applyAppTheme, readAppTheme, SYSTEM_THEME } from '../model/AppTheme';
import { hasAcceptedAgreement } from '../model/AppAgreement';
import { applyTypography, readTypography } from '../model/AppTypography';
import { appVpnRuntime } from '../model/VpnRuntime';
import { PlatformServices, SHARE_ACTION } from '../services/PlatformServices';

export default class EntryAbility extends UIAbility {
  private shareRequest: number = 0;

  onCreate(want: Want): void {
    this.receiveShare(want);
  }

  onNewWant(want: Want): void {
    this.receiveShare(want);
  }

  private async receiveShare(want: Want): Promise<void> {
    if (want.action !== SHARE_ACTION) {
      return;
    }
    const request = ++this.shareRequest;
    const profile = await PlatformServices.receiveProfile(want);
    if (request === this.shareRequest) {
      AppStorage.setOrCreate('incomingProfile', profile);
    }
  }

  async onWindowStageCreate(stage: window.WindowStage): Promise<void> {
    if (!AppStorage.has('nodeListView')) {
      PersistentStorage.persistProp('nodeListView', false);
    }
    if (!AppStorage.has('emptyStateMotion')) {
      PersistentStorage.persistProp('emptyStateMotion', true);
    }
    if (!AppStorage.has('exitIpCheckMode')) {
      PersistentStorage.persistProp('exitIpCheckMode', 'ask');
    }
    if (!AppStorage.has('professionalMode')) {
      PersistentStorage.persistProp('professionalMode', true);
    }
    if (!AppStorage.has('webDavCards')) {
      PersistentStorage.persistProp('webDavCards', '[]');
    }
    if (deviceInfo.deviceType === deviceInfo.DeviceTypes.TYPE_PHONE ||
        deviceInfo.deviceType === deviceInfo.DeviceTypes.TYPE_TABLET) {
      try {
        const mainWindow = stage.getMainWindowSync();
        await mainWindow.setWindowLayoutFullScreen(true);
        await mainWindow.setWindowSystemBarEnable(['status', 'navigation']);
        await mainWindow.setWindowSystemBarProperties({
          statusBarColor: '#00000000',
          navigationBarColor: '#00000000'
        });
      } catch {
        hilog.warn(0x1111, 'VelaLink', 'Could not configure the immersive window');
      }
    }
    const theme = readAppTheme(this.context);
    AppStorage.setOrCreate('appTheme', theme);
    const agreementAccepted = hasAcceptedAgreement(this.context);
    AppStorage.setOrCreate('appAgreementAccepted', agreementAccepted);
    try {
      if (agreementAccepted) {
        await appVpnRuntime.initialize(this.context);
      }
      await stage.loadContent('pages/Index');
    } catch {
      hilog.error(0x1111, 'VelaLink', 'Could not load the main page');
      return;
    }
    try {
      applyAppTheme(this.context, theme);
    } catch {
      AppStorage.setOrCreate('appTheme', SYSTEM_THEME);
      hilog.warn(0x1111, 'VelaLink', 'Could not restore the app theme');
    }
    try {
      applyTypography(this.context, readTypography(this.context));
    } catch {
      hilog.warn(0x1111, 'VelaLink', 'Could not restore typography');
    }
  }

  onDestroy(): Promise<void> {
    this.shareRequest++;
    return appVpnRuntime.shutdown();
  }
}
