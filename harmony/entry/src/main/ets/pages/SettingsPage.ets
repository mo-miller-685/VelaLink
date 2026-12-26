import { ConfigurationConstant } from '@kit.AbilityKit';
import { KeyCode, pointer } from '@kit.InputKit';
import {
  NODE_MODE_SPEED,
  NodeRoute,
  ROUTE_ABOUT,
  ROUTE_APPS,
  ROUTE_BACKUP,
  ROUTE_CORE_TOOLS,
  ROUTE_DIAGNOSTICS,
  ROUTE_DNS,
  ROUTE_LOGS,
  ROUTE_MANAGE,
  ROUTE_NODES,
  ROUTE_PREVIEW,
  ROUTE_SUBSCRIPTIONS,
  ROUTE_THEME,
  ROUTE_TUN
} from '../model/RouteParams';
import { ModeLibrary, ProfileInfo } from '../vpn/VpnFiles';
import { SYSTEM_THEME } from '../model/AppTheme';
import { VpnRuntime } from '../model/VpnRuntime';
import { SheetController } from '../model/SheetModels';
import { settingsScroller, subscriptionsScroller } from '../ui/NavigationScrollers';
import {
  BACKGROUND,
  BODY_SIZE,
  BOTTOM_CONTENT_INSET,
  INK,
  LINE,
  MUTED,
  PAGE_MAX_WIDTH,
  PAGE_PADDING,
  PAGE_TOP_PADDING,
  PRIMARY,
  ROW_HEIGHT,
  SIDE_NAV_WIDTH
} from '../ui/Theme';
import { SettingRow } from '../components/SettingRow';
import { DetailField, SectionHeading } from '../components/PagePatterns';
import { TermHelp } from '../components/TermHelp';
import { formatDate } from '../ui/Format';
import { themeLabel } from './ThemeSettingsPage';

const UPDATE_INTERVALS: number[] = [0, 360, 720, 1440];
const UPDATE_OPTIONS: SelectOption[] = [
  { value: $r('app.string.settings_off') }, { value: $r('app.string.settings_hours_6') }, { value: $r('app.string.settings_hours_12') }, { value: $r('app.string.settings_hours_24') }
];
const MAX_INITIAL_LIST_WIDTH: number = 370;
const MIN_DETAIL_WIDTH: number = 320;
const SPLITTER_WIDTH: number = 16;
const KEYBOARD_RESIZE_STEP: number = 20;

function minimumSettingsListWidth(windowWidth: number): number {
  return Math.min((windowWidth - SIDE_NAV_WIDTH) * 0.44, MAX_INITIAL_LIST_WIDTH);
}

export function canShowSettingsChildAlongsideParent(windowWidth: number): boolean {
  return windowWidth - SIDE_NAV_WIDTH - minimumSettingsListWidth(windowWidth) - SPLITTER_WIDTH >= 2 * MIN_DETAIL_WIDTH;
}

@Component
export struct SettingsPage {
  @Prop bottomInset: number = BOTTOM_CONTENT_INSET;
  @Prop splitView: boolean = false;
  @Consume('appStack') stack: NavPathStack;
  @Consume('appWindowWidth') private windowWidth: number;
  @Consume('settingsSelection') private selection: string;
  @Consume('settingsChildDepth') private childDepth: number;
  @Consume('vpnSettings') settings: ModeLibrary;
  @Consume('vpnRuntime') runtime: VpnRuntime;
  @Consume('sheetController') sheets: SheetController;
  @StorageProp('appTheme') private theme: ConfigurationConstant.ColorMode = SYSTEM_THEME;
  @StorageProp('professionalMode') private professional: boolean = true;
  @State private preferredListWidth: number = 0;
  @State private splitterHighlighted: boolean = false;
  private dragStartWidth: number = 0;
  detailStack?: NavPathStack;
  childStack?: NavPathStack;
  @BuilderParam detailPane: () => void;
  @BuilderParam childPane: () => void;
  private changingPane: boolean = false;
  onExit: () => void = (): void => {};

  private async open(name: string, params: Object | null = null): Promise<void> {
    const path = new NavPathInfo(name, params);
    const detail = this.detailStack;
    if (!this.splitView || detail === undefined) {
      this.stack.pushPath(path, true);
      return;
    }
    const names = detail.getAllPathName();
    const child = this.childStack;
    if (this.changingPane) {
      return;
    }
    if (child?.getAllPathName().includes(ROUTE_PREVIEW)) {
      this.changingPane = true;
      try {
        const error = await this.runtime.action('discard');
        if (error) {
          this.sheets.openMessage('操作提示', error);
          return;
        }
      } finally {
        this.changingPane = false;
      }
    }
    child?.clear(false);
    if (names.length === 1 && names[0] === name) {
      return;
    }
    detail.clear(false);
    detail.pushPath(path, false);
  }

  private isSelected(name: string): boolean {
    return this.splitView && this.selection === name;
  }

  private showBothDetails(): boolean {
    return this.childDepth > 0 && canShowSettingsChildAlongsideParent(this.windowWidth);
  }

  private showPrimaryDetail(): boolean {
    return this.childDepth === 0 || this.showBothDetails();
  }

  private clampListWidth(width: number): number {
    const reservedWidth = this.showBothDetails() ? 2 * MIN_DETAIL_WIDTH : MIN_DETAIL_WIDTH;
    const maxWidth = this.windowWidth - SIDE_NAV_WIDTH - SPLITTER_WIDTH - reservedWidth;
    return Math.max(minimumSettingsListWidth(this.windowWidth), Math.min(width, maxWidth));
  }

  private openNodeSpeed(): void {
    const route: NodeRoute = { id: '', mode: NODE_MODE_SPEED };
    this.open(ROUTE_NODES, route);
  }

  @Builder
  sectionTitle(label: ResourceStr) {
    Text(label).fontSize(13).fontWeight(FontWeight.Medium).fontColor(MUTED)
      .width('100%').padding({ left: 4 }).margin({ bottom: 6 })
  }

  @Builder
  navigationRow(label: ResourceStr, symbol: Resource, route: string, detail: ResourceStr = '') {
    SettingRow({
      label, detail, symbol, navigation: true, selected: this.isSelected(route),
      onRowClick: () => {
        if (route === ROUTE_NODES) {
          this.openNodeSpeed();
        } else {
          this.open(route);
        }
      }
    })
  }

  @Builder
  profilesSection() {
    Column() {
      this.sectionTitle($r('app.string.settings_profiles_group'))
      this.navigationRow($r('app.string.title_manage'), $r('sys.symbol.folder'), ROUTE_MANAGE)
      this.navigationRow($r('app.string.settings_auto_update'), $r('sys.symbol.arrow_clockwise'), ROUTE_SUBSCRIPTIONS)
      this.navigationRow($r('app.string.title_backup'), $r('sys.symbol.archivebox'), ROUTE_BACKUP)
    }
    .width('100%')
  }

  @Builder
  networkSection() {
    Column() {
      this.sectionTitle($r('app.string.settings_network_group'))
      this.navigationRow($r('app.string.title_apps'), $r('sys.symbol.square_grid_2x2'), ROUTE_APPS)
      if (this.professional) {
        this.navigationRow('DNS', $r('sys.symbol.wifi'), ROUTE_DNS)
        this.navigationRow($r('app.string.settings_tun'), $r('sys.symbol.link'), ROUTE_TUN, this.settings.tunStack ?? 'gvisor')
      }
    }
    .width('100%')
  }

  @Builder
  diagnosticsSection() {
    Column() {
      this.sectionTitle($r('app.string.settings_diagnostics_group'))
      this.navigationRow($r('app.string.title_diagnostics'), $r('sys.symbol.signal_check'), ROUTE_DIAGNOSTICS)
      this.navigationRow($r('app.string.action_probe_nodes'), $r('sys.symbol.performance'), ROUTE_NODES)
      if (this.professional) {
        this.navigationRow($r('app.string.title_core_tools'), $r('sys.symbol.slider_horizontal_2'), ROUTE_CORE_TOOLS)
        this.navigationRow($r('app.string.title_logs'), $r('sys.symbol.doc_text'), ROUTE_LOGS)
      }
    }
    .width('100%')
  }

  @Builder
  appSection() {
    Column() {
      this.sectionTitle($r('app.string.settings_app_group'))
      this.navigationRow($r('app.string.title_theme'), $r('sys.symbol.sun_max'), ROUTE_THEME, themeLabel(this.theme))
      this.navigationRow($r('app.string.title_about'), $r('sys.symbol.info_circle'), ROUTE_ABOUT)
      SettingRow({ label: $r('app.string.settings_exit'), symbol: $r('sys.symbol.power'), navigation: true,
        showChevron: false, onRowClick: this.onExit })
    }
    .width('100%')
  }

  @Builder
  settingsList() {
    Scroll(settingsScroller) {
      Column({ space: 18 }) {
        this.profilesSection()
        this.networkSection()
        this.diagnosticsSection()
        this.appSection()
      }
      .width('100%')
      .padding({
        left: this.splitView ? 16 : PAGE_PADDING,
        right: this.splitView ? 16 : PAGE_PADDING,
        top: PAGE_TOP_PADDING,
        bottom: this.bottomInset
      })
    }
    .id('settings-list')
    .width('100%').height('100%')
    .align(Alignment.Top)
    .scrollBar(this.splitView ? BarState.Auto : BarState.Off)
  }

  @Builder
  splitter() {
    Stack() {
      Row().width(1).height('100%').backgroundColor(LINE)
      Row().width(3).height(32).borderRadius(2)
        .backgroundColor(this.splitterHighlighted ? PRIMARY : MUTED)
    }
    .id('settings-splitter')
    .width(SPLITTER_WIDTH).height('100%')
    .backgroundColor(BACKGROUND)
    .focusable(true)
    .accessibilityText($r('app.string.settings_resize_list'))
    .onHover((hovered: boolean) => {
      this.splitterHighlighted = hovered;
      const cursor = this.getUIContext().getCursorController();
      if (hovered) {
        cursor.setCursor(pointer.PointerStyle.RESIZE_LEFT_RIGHT);
      } else {
        cursor.restoreDefault();
      }
    })
    .onKeyEvent((event: KeyEvent) => {
      if (event.type !== KeyType.Down) {
        return false;
      }
      const width = this.clampListWidth(this.preferredListWidth);
      if (event.keyCode === KeyCode.KEYCODE_DPAD_LEFT) {
        this.preferredListWidth = this.clampListWidth(width - KEYBOARD_RESIZE_STEP);
        return true;
      }
      if (event.keyCode === KeyCode.KEYCODE_DPAD_RIGHT) {
        this.preferredListWidth = this.clampListWidth(width + KEYBOARD_RESIZE_STEP);
        return true;
      }
      return false;
    })
    .gesture(PanGesture({ direction: PanDirection.Horizontal, fingers: 1 })
      .onActionStart(() => {
        this.splitterHighlighted = true;
        this.dragStartWidth = this.clampListWidth(this.preferredListWidth);
      })
      .onActionUpdate((event: GestureEvent) => {
        this.preferredListWidth = this.clampListWidth(this.dragStartWidth + event.offsetX);
      })
      .onActionEnd(() => { this.splitterHighlighted = false; })
      .onActionCancel(() => { this.splitterHighlighted = false; }))
  }

  build() {
    Row() {
      if (this.splitView) {
        Column() {
          this.settingsList()
        }
        .width(this.clampListWidth(this.preferredListWidth)).height('100%')

        this.splitter()

        Row() {
          Column() {
            this.detailPane()
          }
          .id('settings-detail')
          .width(0).layoutWeight(this.showPrimaryDetail() ? 1 : 0).height('100%')
          .visibility(this.showPrimaryDetail() ? Visibility.Visible : Visibility.None)
          .border({ width: { right: this.showBothDetails() ? 1 : 0 }, color: LINE })

          Column() {
            this.childPane()
          }
          .id('settings-child-detail')
          .width(0).layoutWeight(this.childDepth > 0 ? 1 : 0).height('100%')
          .visibility(this.childDepth > 0 ? Visibility.Visible : Visibility.None)
        }
        .layoutWeight(1).height('100%')
      } else {
        Column() {
          this.settingsList()
        }
        .width('100%').height('100%').constraintSize({ maxWidth: PAGE_MAX_WIDTH })
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(this.splitView ? FlexAlign.Start : FlexAlign.Center)
    .backgroundColor(BACKGROUND)
  }
}

@Component
export struct SubscriptionSettingsPage {
  @Consume('appPageContentWidth') private pageContentWidth: number;
  @Consume('vpnSettings') settings: ModeLibrary;
  @Consume('vpnActiveProfile') activeProfile: ProfileInfo | undefined;
  @Consume('vpnRuntime') runtime: VpnRuntime;
  @Consume('sheetController') sheets: SheetController;
  @State private saving: boolean = false;

  private updateIndex(): number {
    return Math.max(0, UPDATE_INTERVALS.indexOf(this.settings.updateInterval ?? 0));
  }

  private rememberedInterval(): number {
    const value = this.settings.lastUpdateInterval ?? 0;
    return value > 0 && UPDATE_INTERVALS.includes(value) ? value : 360;
  }

  private subscription(): ProfileInfo | undefined {
    return this.activeProfile?.source === '订阅' ? this.activeProfile :
      this.settings.profiles.find((profile: ProfileInfo) => profile.source === '订阅');
  }

  private async configure(action: string, value: string): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    try {
      const error = await this.runtime.action(action, value);
      if (error) {
        this.sheets.openMessage('设置', error);
      }
    } finally {
      this.saving = false;
    }
  }

  build() {
    Scroll(subscriptionsScroller) {
      Column({ space: 16 }) {
        Column() {
          Row({ space: 4 }) {
            Text($r('app.string.settings_auto_update')).fontSize(BODY_SIZE).fontColor(INK).layoutWeight(1)
            TermHelp({ title: $r('app.string.settings_auto_update'),
              explanation: $r('app.string.settings_auto_update_note') })
            Toggle({ type: ToggleType.Switch, isOn: this.updateIndex() > 0 })
              .selectedColor(PRIMARY).enabled(!this.saving)
              .accessibilityText($r('app.string.settings_auto_update'))
              .onChange((enabled: boolean) => {
                if (enabled !== (this.updateIndex() > 0)) {
                  this.configure('updateInterval', enabled ? String(this.rememberedInterval()) : '0');
                }
              })
          }
          .width('100%').constraintSize({ minHeight: ROW_HEIGHT }).border({ width: { bottom: 1 }, color: LINE })
          Row({ space: 12 }) {
            Text($r('app.string.subscription_interval')).fontSize(BODY_SIZE).fontColor(INK).layoutWeight(1)
            Select(UPDATE_OPTIONS)
              .selected(this.updateIndex()).value(UPDATE_OPTIONS[this.updateIndex()].value)
              .enabled(!this.saving)
              .accessibilityText($r('app.string.subscription_interval'))
              .onSelect((index: number) => { this.configure('updateInterval', String(UPDATE_INTERVALS[index])); })
          }
          .width('100%').constraintSize({ minHeight: ROW_HEIGHT }).border({ width: { bottom: 1 }, color: LINE })
          Row({ space: 12 }) {
            Text($r('app.string.settings_update_on_start')).fontSize(BODY_SIZE).fontColor(INK).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.updateIndex() > 0 && this.settings.updateOnStart === true })
              .selectedColor(PRIMARY).enabled(!this.saving && this.updateIndex() > 0)
              .accessibilityText($r('app.string.settings_update_on_start'))
              .onChange((enabled: boolean) => { this.configure('updateOnStart', String(enabled)); })
          }
          .width('100%').constraintSize({ minHeight: ROW_HEIGHT })
        }
        .width('100%')
        if (this.subscription() !== undefined) {
          Column() {
            SectionHeading({ title: $r('app.string.config_subscription') })
            DetailField({ label: $r('app.string.title_profile'), value: this.subscription()?.title ?? '—' })
            DetailField({ label: $r('app.string.subscription_last_update'),
              value: formatDate(this.subscription()?.updatedAt), divider: false })
          }
          .width('100%')
        }
      }
      .width('100%').constraintSize({ maxWidth: this.pageContentWidth })
      .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: PAGE_TOP_PADDING, bottom: 40 })
    }
    .width('100%').height('100%').align(Alignment.Top).backgroundColor(BACKGROUND)
  }
}
