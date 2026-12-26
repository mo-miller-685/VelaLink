import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';
import { generateBarcode, scanCore } from '@kit.ScanKit';
import { ComponentContent, LengthMetrics, uiMaterial } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  HdsNavigation,
  HdsNavigationMenuItemOptions,
  HdsNavigationTitleBarOptions,
  HdsNavDestination,
  HdsNavDestinationTitleMode
} from '@kit.UIDesignKit';
import { emptySharedProfile, PlatformServices, SharedProfile } from '../services/PlatformServices';
import { AgreementGate } from '../components/AgreementGate';
import { acceptAgreement } from '../model/AppAgreement';
import {
  NodeProbeCommand,
  NodeSelectCommand,
  ProfileActionCommand,
  SheetChoice,
  SheetController,
  SheetNode
} from '../model/SheetModels';
import {
  appVpnRuntime,
  emptyModeLibrary,
  emptyVpnStatus,
  TrafficSample,
  VpnRuntime,
  VpnRuntimeCallbacks
} from '../model/VpnRuntime';
import { ModeLibrary, profileDocumentName, profileDocumentSuffix, ProfileInfo, ProviderInfo, TrafficBucket,
  VpnStatus, VpnView } from '../vpn/VpnFiles';
import { NODE_AUTO, NODE_FALLBACK, NODE_MANUAL } from '../model/NodeSelection';
import {
  CoreToolsRoute,
  FlowRoute,
  NodeRoute,
  PROFILE_SOURCE_RULES,
  ProfileRoute,
  ROUTE_ABOUT,
  ROUTE_APPS,
  ROUTE_BACKUP,
  ROUTE_CONNECTIONS,
  ROUTE_CORE_TOOLS,
  ROUTE_DIAGNOSTICS,
  ROUTE_DNS,
  ROUTE_FLOW,
  ROUTE_LOGS,
  ROUTE_IMPORT,
  ROUTE_MANAGE,
  ROUTE_GROUPS,
  ROUTE_NODES,
  ROUTE_ORDER,
  ROUTE_PREVIEW,
  ROUTE_PROFILE,
  ROUTE_PROFILE_SOURCE,
  ROUTE_ROUTES_ROOT,
  ROUTE_SHELL,
  ROUTE_SUBSCRIPTIONS,
  ROUTE_THEME,
  ROUTE_TUN,
  ROUTE_USAGE,
  ROUTE_WEBDAV,
  WebDavRoute,
  NODE_MODE_SELECT,
  NODE_MODE_SPEED
} from '../model/RouteParams';
import { formatDate } from '../ui/Format';
import {
  aboutScroller,
  activeConnectionsScroller,
  appsScroller,
  backupScroller,
  connectionsScroller,
  coreToolsScroller,
  diagnosticsScroller,
  dnsScroller,
  flowScroller,
  groupsScroller,
  homeScroller,
  importScroller,
  logsScroller,
  manageScroller,
  nodesScroller,
  orderScroller,
  previewScroller,
  profileScroller,
  profileSourceScroller,
  routesScroller,
  settingsScroller,
  subscriptionsScroller,
  themeScroller,
  tunScroller,
  usageScroller,
  webDavScroller
} from '../ui/NavigationScrollers';
import { BACKGROUND, DANGER, INK, LINE, MUTED, PAGE_BOTTOM_INSET, PAGE_MAX_WIDTH, PAGE_PADDING, PRIMARY, SHORT_WINDOW_HEIGHT,
  SIDE_NAV_MIN_WIDTH, SIDE_NAV_WIDTH, SURFACE, SURFACE_2, TWO_COLUMN_MIN_WIDTH, WIDE_TEXT_MAX_WIDTH } from '../ui/Theme';
import { iconMenu, pageTitleBar, textMenu } from '../ui/TitleBar';
import { localizedText } from '../ui/LocalizedText';
import { ShellTabs } from './ShellTabs';
import { RoutesPage } from './RoutesPage';
import { canShowSettingsChildAlongsideParent, SubscriptionSettingsPage } from './SettingsPage';
import { EmptyState } from '../components/PagePatterns';
import { SettingsRouteContent } from './SettingsRouteContent';
import { ThemeSettingsPage } from './ThemeSettingsPage';
import { PlaceholderPage } from './PlaceholderPage';
import { ProfileOrderPage } from './ProfilePages';
import { ProfileSourcePage } from './ProfileSourcePage';
import { ProfileBackupPage, WebDavProfilePage } from './ProfileBackupPage';
import { NodeSearchPage } from './NodeSearchPage';
import { ProxyGroupsPage } from './ProxyGroupsPage';
import { LogsPage } from './LogsPage';
import { CoreToolsPage } from './CoreToolsPage';
import { AppSplitPage, DiagnosticsPage, TunPage } from './NetworkPages';
import { UsagePage } from './TrafficUsagePage';
import { AboutPage } from './AboutPage';
import { ConnectionDetailPage } from './ConnectionPages';

interface ProfileMenuActions extends NodeViewMenuOptions {
  updated: ResourceStr;
  hasProviders: boolean;
  canRefresh: boolean;
  openSource: () => void;
  openRules: () => void;
  showProviders: () => void;
  refresh: () => void;
  use: () => void;
  rename: () => void;
}

interface NodeViewMenuOptions {
  listView: boolean;
  showTabs: () => void;
  showList: () => void;
}

interface ProfileShareActions {
  hasLink: boolean;
  link: () => void;
  original: () => void;
  qr: () => void;
}

const MAX_SCAN_TEXT_LENGTH = 8192;
const SINGLE_QR_MAX_BYTES = 2048;

const NODE_STRATEGY_MENU = 'node-strategy-menu';
const NODE_VIEW_MENU = 'node-view-menu';
const NODE_STRATEGIES: number[] = [NODE_AUTO, NODE_MANUAL, NODE_FALLBACK];

interface NodeStrategyMenuOptions {
  selected: number;
  choose: (strategy: number) => void;
}

function nodeStrategyLabel(strategy: number): string {
  switch (strategy) {
    case NODE_AUTO:
      return '自动选择';
    case NODE_FALLBACK:
      return '故障转移';
    default:
      return '手动';
  }
}

@Builder
function nodeStrategyActions(options: NodeStrategyMenuOptions) {
  Menu() {
    ForEach(NODE_STRATEGIES, (strategy: number) => {
      MenuItem({ content: nodeStrategyLabel(strategy) })
        .selected(strategy === options.selected)
        .selectIcon(true)
        .onClick(() => {
          options.choose(strategy);
        })
    }, (strategy: number) => String(strategy))
  }
}

@Builder
function nodeViewActions(options: NodeViewMenuOptions) {
  Menu() {
    MenuItemGroup({ header: $r('app.string.nodes_view_mode') }) {
      MenuItem({ content: $r('app.string.nodes_view_tabs') }).selected(!options.listView).selectIcon(true)
        .onClick(options.showTabs)
      MenuItem({ content: $r('app.string.nodes_view_list') }).selected(options.listView).selectIcon(true)
        .onClick(options.showList)
    }
  }
}

@Builder
function profileActions(actions: ProfileMenuActions) {
  Menu() {
    MenuItemGroup({ header: actions.updated }) {
      MenuItem({ content: '配置原文' }).onClick(actions.openSource)
      MenuItem({ content: '规则覆写' }).onClick(actions.openRules)
      if (actions.hasProviders) {
        MenuItem({ content: '代理集合' }).onClick(actions.showProviders)
      }
    }
    MenuItemGroup() {
      if (actions.canRefresh) {
        MenuItem({ content: '刷新订阅' }).onClick(actions.refresh)
      }
      MenuItem({ content: '使用配置' }).onClick(actions.use)
      MenuItem({ content: '重命名' }).onClick(actions.rename)
    }
    MenuItemGroup({ header: $r('app.string.nodes_view_mode') }) {
      MenuItem({ content: $r('app.string.nodes_view_tabs') }).selected(!actions.listView).selectIcon(true)
        .onClick(actions.showTabs)
      MenuItem({ content: $r('app.string.nodes_view_list') }).selected(actions.listView).selectIcon(true)
        .onClick(actions.showList)
    }
  }
  .width(236)
}

@Builder
function routesPlaceholder() {
  Column() {
    EmptyState({ artwork: $r('app.media.empty_profiles'), title: $r('app.string.routes_select_profile'), compact: true })
  }
  .width('100%').height('100%').justifyContent(FlexAlign.Center)
}

@Builder
function profileShareActions(actions: ProfileShareActions) {
  Menu() {
    if (actions.hasLink) {
      MenuItem({ content: $r('app.string.config_subscription') }).onClick(actions.link)
    }
    MenuItem({ content: $r('app.string.config_share_file') }).onClick(actions.original)
    MenuItem({ content: $r('app.string.config_share_qr') }).onClick(actions.qr)
  }
  .width(188)
}

@Entry
@Component
struct Index {
  @Provide('appWindowWidth') private windowWidth: number = 0;
  @Provide('appPageContentWidth') private pageContentWidth: number = PAGE_MAX_WIDTH;
  @State private windowHeight: number = 0;
  @Provide('appStack') stack: NavPathStack = new NavPathStack();
  @Provide('settingsSelection') private settingsSelection: string = '';
  private settingsStack: NavPathStack = new NavPathStack();
  @Provide('settingsChildDepth') private settingsChildDepth: number = 0;
  private settingsChildStack: NavPathStack = new NavPathStack();
  private routesStack: NavPathStack = new NavPathStack();
  private routesPlaceholderContent = new ComponentContent(this.getUIContext(), wrapBuilder(routesPlaceholder));
  private connectionsStack: NavPathStack = new NavPathStack();
  @State private routesListWidth: number = 0;
  @State private routesDepth: number = 0;
  @State private routesProfile: ProfileRoute | undefined = undefined;
  @State private routesRootProfile: ProfileRoute | undefined = undefined;
  @State private connectionsDepth: number = 0;
  private switchingOverviewPane: boolean = false;
  @Provide('vpnStatus') status: VpnStatus = emptyVpnStatus();
  @Provide('vpnProfiles') profiles: ProfileInfo[] = [];
  @Provide('vpnActiveProfile') activeProfile: ProfileInfo | undefined = undefined;
  @Provide('vpnCandidate') candidate: ProfileInfo | undefined = undefined;
  @Provide('vpnFamily') family: number = 0;
  @Provide('vpnPolicy') policy: number = 0;
  @Provide('vpnSettings') settings: ModeLibrary = emptyModeLibrary();
  @Provide('vpnDelays') delays: Record<string, number> = {};
  @Provide('vpnHistory') history: TrafficBucket[] = [];
  @Provide('vpnVerification') verification: string = '';
  @Provide('vpnRouteCheck') routeCheck: string = '';
  @Provide('vpnRuntime') runtime: VpnRuntime = appVpnRuntime;
  @Provide('vpnSamples') samples: TrafficSample[] = [];
  @Provide('vpnBusy') busy: string = '';
  @Provide('vpnPending') pending: boolean = false;
  @Provide('appForeground') foreground: boolean = true;
  @Provide('sheetController') sheets: SheetController = new SheetController();
  @Provide('importValue') importValue: string = '';
  @Provide('importError') importError: string = '';
  @Provide('importSharedFile') importSharedFile: SharedProfile = emptySharedProfile();
  @StorageLink('incomingProfile') @Watch('openIncomingProfile') private incomingProfile: SharedProfile =
    emptySharedProfile();
  @StorageLink('nodeListView') private nodeListView: boolean = false;
  @StorageLink('appAgreementAccepted') private agreementAccepted: boolean = false;
  @State selectedTab: number = 0;
  @State private shellVisible: boolean = true;
  @State private preparingShare: boolean = false;
  @State private scanning: boolean = false;
  @State private shareQrImage: image.PixelMap | undefined = undefined;
  @State sheetVisible: boolean = false;
  @State sheetKind: string = '';
  @State sheetTitle: string = '';
  @State sheetNote: string = '';
  @State sheetChoices: SheetChoice[] = [];
  @State sheetNodes: SheetNode[] = [];
  @State sheetInput: string = '';
  @State sheetInputLabel: string = '配置名称';
  @State sheetBusy: boolean = false;
  @State sheetPrimaryLabel: string = '';
  @State sheetDestructive: boolean = false;
  @State sheetAction: string = '';
  @State sheetProfileId: string = '';
  private started: boolean = false;
  private exiting: boolean = false;
  private libraryKey: string = '';
  private lastHistory?: TrafficBucket[];

  aboutToAppear(): void {
    this.wireSheets();
    if (this.agreementAccepted) {
      this.attachRuntime();
    }
  }

  private async confirmAgreement(): Promise<void> {
    const context = this.hostContext();
    if (context === undefined) {
      throw new Error('Missing UI ability');
    }
    await acceptAgreement(context);
    await this.runtime.initialize(context);
    this.attachRuntime();
    this.agreementAccepted = true;
  }

  private attachRuntime(): void {
    const callbacks: VpnRuntimeCallbacks = {
      onView: (view: VpnView, includeLibrary: boolean): void => {
        this.applyView(view, includeLibrary);
      },
      onBusy: (action: string): void => {
        this.busy = action;
      },
      onPending: (value: boolean): void => {
        this.pending = value;
      },
      onSamples: (items: TrafficSample[]): void => {
        this.samples = items;
      },
      onUnavailable: (profileTitle: string): void => {
        this.getUIContext().getPromptAction().showDialog({
          title: $r('app.string.nodes_probe_incomplete'),
          message: '「' + profileTitle + '」的所有节点均未通过本次检测。请检查当前网络或切换配置。',
          buttons: [{ text: '知道了', color: PRIMARY }]
        }).catch(() => {
          hilog.warn(0x1111, 'VelaLink', 'Could not show the node availability alert');
        });
      }
    };
    this.runtime.attach(callbacks);
    if (!this.foreground) {
      this.runtime.pausePolling();
    }
  }

  private applyView(view: VpnView, includeLibrary: boolean): void {
    const status = view.status;
    const current = this.status;
    const flowsChanged = (status.flows !== undefined && status.at !== current.at) ||
      (status.flows === undefined && current.flows !== undefined);
    if (status.id !== current.id || status.phase !== current.phase || status.node !== current.node || flowsChanged ||
      status.message !== current.message || status.needsStop !== current.needsStop ||
      status.stopFailed !== current.stopFailed || status.verification !== current.verification ||
      status.verificationMessage !== current.verificationMessage ||
      status.packetsIn !== current.packetsIn || status.packetsOut !== current.packetsOut ||
      status.mixedPort !== current.mixedPort ||
      status.count !== current.count || status.up !== current.up || status.down !== current.down ||
      status.total !== current.total) {
      this.status = status;
    }
    if (view.verification !== this.verification) {
      this.verification = view.verification;
    }
    if (view.history !== this.lastHistory) {
      this.lastHistory = view.history;
      this.history = view.history;
    }
    if (view.routeCheck !== this.routeCheck) {
      this.routeCheck = view.routeCheck;
    }
    if (!includeLibrary) {
      return;
    }
    const key = JSON.stringify([
      view.family,
      view.settings,
      view.delays,
      view.candidate,
      view.profiles.length,
      view.profile?.id,
      view.profile?.selected,
      view.profile?.groupSelections
    ]);
    if (key === this.libraryKey) {
      return;
    }
    this.libraryKey = key;
    this.profiles = view.profiles;
    this.activeProfile = view.profile;
    this.candidate = view.candidate;
    this.family = view.family;
    this.policy = view.policy;
    this.settings = view.settings;
    this.delays = view.delays;
  }

  private wireSheets(): void {
    this.sheets.openPolicy = (policy: number): void => {
      this.showPolicySheet(policy);
    };
    this.sheets.openMode = (family: number): void => {
      this.showModeSheet(family);
    };
    this.sheets.openNodePreview = (profile: ProfileInfo): void => {
      this.showNodePreviewSheet(profile);
    };
    this.sheets.openRename = (profile: ProfileInfo): void => {
      this.showRenameSheet(profile);
    };
    this.sheets.openRemove = (profile: ProfileInfo): void => {
      this.showRemoveSheet(profile);
    };
    this.sheets.openClose = (id: string, title: string): void => {
      this.showCloseSheet(id, title);
    };
    this.sheets.openMessage = (title: string, message: string): void => {
      this.showMessageSheet(title, message);
    };
  }

  aboutToDisappear(): void {
    this.runtime.stop();
  }

  onPageShow(): void {
    this.foreground = true;
    if (this.agreementAccepted) {
      this.runtime.startPolling();
    }
  }

  onPageHide(): void {
    this.foreground = false;
    this.runtime.pausePolling();
  }

  onBackPress(): boolean {
    if (!this.agreementAccepted) {
      return false;
    }
    return this.stack.getAllPathName().length === 1 ? this.handleShellBack() : this.handleBack();
  }

  private hostContext(): common.UIAbilityContext | undefined {
    return this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch {
      hilog.warn(0x1111, 'VelaLink', 'Could not show action feedback');
    }
  }

  private async scan(stack: NavPathStack): Promise<void> {
    const context = this.hostContext();
    if (!context || this.scanning || this.busy) {
      return;
    }
    this.scanning = true;
    try {
      const outcome = await PlatformServices.scan(context);
      if (outcome.cancelled) {
        return;
      }
      if (outcome.error) {
        this.showToast(outcome.error);
        return;
      }
      const value = outcome.value.trim();
      if (!value || value.length > MAX_SCAN_TEXT_LENGTH) {
        this.showToast(localizedText(this.getUIContext(), $r('app.string.config_qr_bad_content')));
        return;
      }
      if (value.startsWith('vela-part:')) {
        this.showToast(localizedText(this.getUIContext(), $r('app.string.config_qr_legacy')));
        return;
      }
      this.importValue = value;
      this.importError = '';
      this.importSharedFile = emptySharedProfile();
      this.showImport(stack);
      const error = await this.runtime.importText(value);
      const names = stack.getAllPathName();
      if (names[names.length - 1] !== ROUTE_IMPORT || this.importValue !== value || this.importSharedFile.uri) {
        if (!error) {
          await this.runtime.action('discard');
        }
        return;
      }
      if (error) {
        this.importError = error;
      } else {
        stack.replacePath(new NavPathInfo(ROUTE_PREVIEW, null), true);
      }
    } finally {
      this.scanning = false;
    }
  }

  private showImport(stack: NavPathStack = this.stack): void {
    const names: string[] = stack.getAllPathName();
    const top = names.length > 0 ? names[names.length - 1] : '';
    if (top !== ROUTE_IMPORT) {
      stack.pushPath(new NavPathInfo(ROUTE_IMPORT, null), true);
    }
  }

  private openImport(stack: NavPathStack = this.stack): void {
    this.importValue = '';
    this.importError = '';
    this.importSharedFile = emptySharedProfile();
    this.showImport(stack);
  }

  private openIncomingProfile(): void {
    const shared = this.incomingProfile;
    if (!this.started || (!shared.value && !shared.uri && !shared.error)) {
      return;
    }
    this.incomingProfile = emptySharedProfile();
    this.sheetVisible = false;
    this.selectedTab = 1;
    this.importValue = shared.value;
    this.importError = shared.error;
    this.importSharedFile = shared;
    this.showImport();
  }

  private openManage(): void {
    if (this.hasOverviewPane()) {
      this.openOverviewDetail(this.routesStack, ROUTE_MANAGE);
    } else {
      this.stack.pushPath(new NavPathInfo(ROUTE_MANAGE, null), true);
    }
  }

  private hasOverviewPane(): boolean {
    return this.windowWidth >= SIDE_NAV_WIDTH + TWO_COLUMN_MIN_WIDTH;
  }

  private minRoutesListWidth(): number {
    return Math.min(332, Math.max(220, (this.windowWidth - SIDE_NAV_WIDTH) * 0.30));
  }

  private async openOverviewDetail(stack: NavPathStack, name: string, params: Object | null = null): Promise<void> {
    if (this.switchingOverviewPane) {
      return;
    }
    const current = stack.getPathStack();
    if (stack !== this.routesStack && current.length === 1 && current[0].name === name) {
      return;
    }
    if (current.some((page: NavPathInfo) => page.name === ROUTE_PREVIEW)) {
      this.switchingOverviewPane = true;
      try {
        const error = await this.runtime.action('discard');
        if (error) {
          this.sheets.openMessage('操作提示', error);
          return;
        }
      } finally {
        this.switchingOverviewPane = false;
      }
    }
    if (stack !== this.routesStack) {
      stack.setPathStack([new NavPathInfo(name, params)], false);
      return;
    }
    // Reuse the visible pane when switching between a profile and the management view.
    this.routesRootProfile = name === ROUTE_PROFILE ? params as ProfileRoute : undefined;
    if (current.length === 0) {
      stack.pushPath(new NavPathInfo(ROUTE_ROUTES_ROOT, null), false);
    } else if (current.length > 1) {
      stack.popToIndex(0, false);
    }
  }

  private shellDetailStack(): NavPathStack | undefined {
    if (!this.hasOverviewPane()) {
      return undefined;
    }
    switch (this.selectedTab) {
      case 1:
        return this.routesStack;
      case 2:
        return this.connectionsStack;
      case 3:
        return this.settingsChildStack.getAllPathName().length > 0 ? this.settingsChildStack : this.settingsStack;
      default:
        return undefined;
    }
  }

  private handleShellBack(): boolean {
    if (this.handleBack()) {
      return true;
    }
    const stack = this.shellDetailStack();
    return (stack !== undefined && this.popDetail(stack)) || this.handleBack(true);
  }

  private handlePageBack(stack: NavPathStack): boolean {
    if (this.handleBack()) {
      return true;
    }
    // When both settings panes are visible, the framework can deliver back to the parent pane first.
    return stack === this.settingsStack && (this.popDetail(this.settingsChildStack) || this.popDetail(stack));
  }

  private popDetail(stack: NavPathStack): boolean {
    const names = stack.getAllPathName();
    if (names.length === 0) {
      return false;
    }
    if (names[names.length - 1] === ROUTE_PREVIEW) {
      this.discardPreview(stack);
    } else {
      stack.pop(undefined, false);
    }
    return true;
  }

  private discardPreview(stack: NavPathStack): void {
    this.runtime.action('discard').then(() => {
      const names = stack.getAllPathName();
      if (names[names.length - 1] === ROUTE_PREVIEW) {
        stack.pop(undefined, true);
      }
    });
  }

  private handleBack(exitApp: boolean = false): boolean {
    if (this.sheetVisible) {
      this.sheetVisible = false;
      return true;
    }
    if (!exitApp) {
      return false;
    }
    const context = this.hostContext();
    if (context === undefined) {
      return false;
    }
    if (!this.exiting) {
      this.exiting = true;
      this.runtime.disconnect().then(() => context.terminateSelf()).catch(() => {
        this.exiting = false;
        this.showToast('无法退出应用');
      });
    }
    return true;
  }

  private start(): void {
    if (this.started) {
      return;
    }
    this.started = true;
    this.settingsStack.disableAnimation(true);
    this.settingsChildStack.disableAnimation(true);
    this.routesStack.disableAnimation(true);
    this.connectionsStack.disableAnimation(true);
    this.settingsStack.setInterception({
      didShow: () => { this.settingsSelection = this.settingsStack.getAllPathName()[0] ?? ''; }
    });
    this.settingsChildStack.setInterception({
      willShow: () => { this.settingsChildDepth = this.settingsChildStack.getAllPathName().length; }
    });
    this.routesStack.setInterception({
      willShow: () => {
        this.routesDepth = this.routesStack.getAllPathName().length;
        this.routesProfile = this.routesStack.getParamByName(ROUTE_PROFILE)[0] as ProfileRoute | undefined;
      }
    });
    this.connectionsStack.setInterception({
      willShow: () => { this.connectionsDepth = this.connectionsStack.getAllPathName().length; }
    });
    this.stack.pushPath(new NavPathInfo(ROUTE_SHELL, null), false);
    this.openIncomingProfile();
  }

  private showPolicySheet(policy: number): void {
    const labels: string[] = ['规则', '全局', '直连'];
    const details: string[] = ['按应用规则决定流量走向', 'IPv4 和 IPv6 流量均使用所选节点', '接管流量后从本机网络直接连接'];
    const choices: SheetChoice[] = [];
    for (let i = 0; i < labels.length; i++) {
      const choice: SheetChoice = { label: labels[i], detail: details[i], selected: policy === i };
      choices.push(choice);
    }
    this.sheetKind = 'policy';
    this.sheetTitle = '代理模式';
    this.sheetNote = '';
    this.sheetChoices = choices;
    this.sheetNodes = [];
    this.sheetPrimaryLabel = '';
    this.sheetDestructive = false;
    this.sheetBusy = false;
    this.sheetVisible = true;
  }

  private showModeSheet(family: number): void {
    const labels: string[] = ['代理', 'IPv6 分流'];
    const details: string[] = ['接管 IPv4 和 IPv6，支持规则、全局和直连', '原生 IPv6 直连，IPv4 经 IPv6 节点中转'];
    const choices: SheetChoice[] = [];
    for (let i = 0; i < labels.length; i++) {
      const choice: SheetChoice = { label: labels[i], detail: details[i], selected: family === i };
      choices.push(choice);
    }
    this.sheetKind = 'mode';
    this.sheetTitle = '网络模式';
    this.sheetNote = '';
    this.sheetChoices = choices;
    this.sheetNodes = [];
    this.sheetPrimaryLabel = '';
    this.sheetDestructive = false;
    this.sheetBusy = false;
    this.sheetVisible = true;
  }

  private showNodePreviewSheet(profile: ProfileInfo): void {
    const nodes: SheetNode[] = [];
    const count = Math.min(100, profile.nodes.length);
    for (let i = 0; i < count; i++) {
      const item: SheetNode = { name: profile.nodes[i] };
      nodes.push(item);
    }
    this.sheetKind = 'nodePreview';
    this.sheetTitle = '节点预览';
    this.sheetNote = '';
    this.sheetChoices = [];
    this.sheetNodes = nodes;
    this.sheetPrimaryLabel = '完成';
    this.sheetDestructive = false;
    this.sheetBusy = false;
    this.sheetVisible = true;
  }

  private showRenameSheet(profile: ProfileInfo): void {
    this.sheetKind = 'rename';
    this.sheetTitle = '重命名';
    this.sheetNote = '';
    this.sheetInput = profile.title;
    this.sheetInputLabel = '配置名称';
    this.sheetProfileId = profile.id;
    this.sheetPrimaryLabel = '保存';
    this.sheetDestructive = false;
    this.sheetBusy = false;
    this.sheetChoices = [];
    this.sheetNodes = [];
    this.sheetAction = 'rename';
    this.sheetVisible = true;
  }

  private showRemoveSheet(profile: ProfileInfo): void {
    this.sheetKind = 'confirm';
    this.sheetTitle = '移除配置';
    this.sheetNote = '此配置将从本机线路库移除。';
    this.sheetPrimaryLabel = '移除配置';
    this.sheetDestructive = true;
    this.sheetBusy = false;
    this.sheetChoices = [];
    this.sheetNodes = [];
    this.sheetAction = 'remove';
    this.sheetProfileId = profile.id;
    this.sheetVisible = true;
  }

  private showCloseSheet(id: string, title: string): void {
    this.sheetKind = 'confirm';
    this.sheetTitle = title;
    this.sheetNote = id === '*' ? '将终止当前全部连接。' : '将终止这条连接。';
    this.sheetPrimaryLabel = '确认终止';
    this.sheetDestructive = true;
    this.sheetBusy = false;
    this.sheetChoices = [];
    this.sheetNodes = [];
    this.sheetAction = 'close';
    this.sheetProfileId = id;
    this.sheetVisible = true;
  }

  private showMessageSheet(title: string, message: string): void {
    this.sheetKind = 'message';
    this.sheetTitle = title;
    this.sheetNote = message;
    this.sheetPrimaryLabel = '完成';
    this.sheetDestructive = false;
    this.sheetBusy = false;
    this.sheetChoices = [];
    this.sheetNodes = [];
    this.sheetAction = '';
    this.sheetVisible = true;
  }

  private chooseSheet(index: number): void {
    if (this.sheetKind === 'policy') {
      this.runSheetAction('policy', String(index));
      return;
    }
    if (this.sheetKind === 'mode') {
      this.runSheetAction('family', String(index));
      return;
    }
  }

  private primarySheetAction(): void {
    if (this.sheetKind === 'message' || this.sheetKind === 'nodePreview') {
      this.sheetVisible = false;
      return;
    }
    if (this.sheetKind === 'rename') {
      const text = this.sheetInput.trim();
      if (text.length === 0) {
        this.sheetNote = '请输入配置名称';
        return;
      }
      const command: ProfileActionCommand = { id: this.sheetProfileId, index: 0, text: text };
      this.runSheetAction('rename', JSON.stringify(command));
      return;
    }
    if (this.sheetKind === 'confirm') {
      if (this.sheetAction === 'close') {
        this.runSheetAction('close', this.sheetProfileId);
        return;
      }
      if (this.sheetAction === 'remove') {
        const command: ProfileActionCommand = { id: this.sheetProfileId, index: 0, text: '' };
        this.runSheetAction('remove', JSON.stringify(command));
      }
    }
  }

  private async runSheetAction(action: string, value: string): Promise<void> {
    if (this.sheetBusy) {
      return;
    }
    this.sheetBusy = true;
    const error = await this.runtime.action(action, value);
    this.sheetBusy = false;
    if (error.length > 0) {
      this.sheetKind = 'message';
      this.sheetTitle = '操作提示';
      this.sheetNote = error;
      this.sheetPrimaryLabel = '完成';
      this.sheetDestructive = false;
      this.sheetChoices = [];
      this.sheetNodes = [];
      this.sheetAction = '';
      return;
    }
    this.sheetVisible = false;
  }

  private sheetOptions(): SheetOptions {
    const centered = this.windowWidth >= SIDE_NAV_MIN_WIDTH && this.windowHeight >= SHORT_WINDOW_HEIGHT;
    const options: SheetOptions = {
      height: this.sheetKind === 'nodePreview' ? SheetSize.LARGE : SheetSize.FIT_CONTENT,
      title: { title: this.sheetTitle },
      showClose: true,
      dragBar: !centered,
      preferType: centered ? SheetType.CENTER : SheetType.BOTTOM,
      backgroundColor: SURFACE,
      blurStyle: BlurStyle.NONE,
      maskColor: '#16162255',
      keyboardAvoidMode: SheetKeyboardAvoidMode.TRANSLATE_AND_RESIZE,
      onDisappear: () => {
        if (!this.sheetVisible) {
          this.clearProfileQr();
        }
      }
    };
    return options;
  }

  @Builder
  private sheetBuilder() {
    Column({ space: 12 }) {
      if (this.sheetKind === 'profileQr') {
        Text(this.sheetNote).fontSize(14).fontColor(INK)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.shareQrImage !== undefined) {
          Column() {
            Image(this.shareQrImage)
              .width('100%').aspectRatio(1).objectFit(ImageFit.Contain)
              .interpolation(ImageInterpolation.None)
              .accessibilityText($r('app.string.config_share_qr_label'))
          }
          .width('100%').constraintSize({ maxWidth: Math.min(300, Math.max(174, this.windowHeight - 158)) })
          .padding(12).backgroundColor(Color.White).borderRadius(12)
        }
        Text($r('app.string.config_share_qr_hint')).fontSize(13).fontColor(MUTED)
      } else if (this.sheetKind === 'nodePreview') {
        List({ space: 0 }) {
          ForEach(this.sheetNodes, (node: SheetNode, index: number) => {
            ListItem() {
              Text(node.name)
                .fontSize(14)
                .fontColor(INK)
                .width('100%')
                .padding({ top: 12, bottom: 12 })
                .border({ width: { bottom: 1 }, color: LINE })
            }
          }, (node: SheetNode, index: number) => index + ':' + node.name)
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      } else if (this.sheetKind === 'rename') {
        Column({ space: 8 }) {
          Text(this.sheetInputLabel).fontSize(12).fontColor(MUTED).width('100%')
          TextInput({ text: this.sheetInput, placeholder: $r('app.string.config_name_hint') })
            .height(48)
            .fontSize(15)
            .backgroundColor(SURFACE_2)
            .borderRadius(12)
            .padding({ left: 12, right: 12 })
            .onChange((value: string) => {
              this.sheetInput = value;
            })
        }
        .width('100%')
      } else {
        if (this.sheetNote.length > 0) {
          Text(this.sheetNote).fontSize(13).fontColor(MUTED).width('100%').lineHeight(20)
        }
        if (this.sheetChoices.length > 0) {
          Column() {
            ForEach(this.sheetChoices, (choice: SheetChoice, index: number) => {
              Button({ type: ButtonType.Normal }) {
                Row() {
                  Column({ space: 4 }) {
                    Text(choice.label).fontSize(15).fontColor(INK)
                    if (choice.detail.length > 0) {
                      Text(choice.detail).fontSize(12).fontColor(MUTED)
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  if (choice.selected) {
                    SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([PRIMARY])
                  }
                }
                .width('100%')
                .padding({ top: 12, bottom: 12 })
              }
              .width('100%')
              .backgroundColor(Color.Transparent)
              .border({ width: { bottom: 1 }, color: LINE })
              .onClick(() => {
                this.chooseSheet(index);
              })
            }, (choice: SheetChoice, index: number) => index + ':' + choice.label)
          }
          .width('100%')
        }
      }

      if (this.sheetPrimaryLabel.length > 0) {
        Button({ type: ButtonType.Normal }) {
          if (this.sheetBusy) {
            LoadingProgress().width(22).height(22).color(Color.White)
          } else {
            Text(this.sheetPrimaryLabel).fontSize(15).fontColor(Color.White)
          }
        }
        .width('100%')
        .height(48)
        .borderRadius(14)
        .backgroundColor(this.sheetDestructive ? '#A5223A' : PRIMARY)
        .enabled(!this.sheetBusy)
        .onClick(() => {
          this.primarySheetAction();
        })
      }

      if (this.sheetKind === 'policy' || this.sheetKind === 'mode') {
        Button($r('app.string.action_cancel'))
          .width('100%')
          .height(44)
          .fontSize(14)
          .fontColor(INK)
          .backgroundColor(SURFACE_2)
          .borderRadius(14)
          .onClick(() => {
            this.sheetVisible = false;
          })
      }
    }
    .width('100%')
    .padding({ left: 24, right: 24, top: 8, bottom: 16 })
  }

  private focusedRoutesId(): string {
    const route = this.routesProfile ?? this.routesRootProfile;
    return this.routesDepth > 0 && route !== undefined ? this.routedProfile(route)?.id ?? '' : '';
  }

  private routesRootTitleBar(): HdsNavigationTitleBarOptions {
    const profile = this.routesRootProfile;
    return profile === undefined ? pageTitleBar($r('app.string.title_manage'), this.manageMenu(this.routesStack)) :
      pageTitleBar($r('app.string.title_profile'), this.profileMenu(profile, this.routesStack));
  }

  private shellTitle(): ResourceStr {
    switch (this.selectedTab) {
      case 0:
        return 'VelaLink';
      case 1:
        return $r('app.string.tab_routes');
      case 2:
        return $r('app.string.tab_connections');
      case 3:
        return $r('app.string.tab_settings');
      default:
        return 'VelaLink';
    }
  }

  private shellTitleBar(): HdsNavigationTitleBarOptions {
    const menu: HdsNavigationMenuItemOptions[] = [];
    if (this.selectedTab === 0 && !this.hasOverviewPane()) {
      menu.push(textMenu(this.family === 0 ? $r('app.string.mode_proxy') : $r('app.string.mode_ipv6'), () => {
        this.sheets.openMode(this.family);
      }));
    }
    if (this.selectedTab === 1) {
      menu.push(...this.importMenu());
      menu.push(iconMenu($r('sys.symbol.plus'), $r('app.string.title_import'), () => { this.openImport(); }));
      menu.push(iconMenu($r('sys.symbol.more'), $r('app.string.title_manage'), () => { this.openManage(); }));
    }
    const options = pageTitleBar(this.shellTitle(), menu);
    let end = LengthMetrics.vp(PAGE_PADDING);
    if (this.selectedTab === 1 && this.hasOverviewPane()) {
      const detailWidth = this.windowWidth - SIDE_NAV_WIDTH - (this.routesListWidth || this.minRoutesListWidth());
      end = LengthMetrics.percent((detailWidth + PAGE_PADDING) / this.windowWidth);
    }
    options.padding = { end: end };
    return options;
  }

  private currentScroller(): Scroller {
    switch (this.selectedTab) {
      case 1:
        return routesScroller;
      case 2:
        return connectionsScroller;
      case 3:
        return settingsScroller;
      default:
        return homeScroller;
    }
  }

  private routeTitle(name: string): ResourceStr {
    switch (name) {
      case ROUTE_IMPORT:
        return $r('app.string.title_import');
      case ROUTE_PREVIEW:
        return $r('app.string.title_preview');
      case ROUTE_MANAGE:
        return $r('app.string.title_manage');
      case ROUTE_ORDER:
        return $r('app.string.title_order');
      case ROUTE_PROFILE:
        return $r('app.string.title_profile');
      case ROUTE_NODES:
        return $r('app.string.title_nodes');
      case ROUTE_TUN:
        return 'TUN';
      case ROUTE_APPS:
        return $r('app.string.title_apps');
      case ROUTE_DIAGNOSTICS:
        return $r('app.string.title_diagnostics');
      case ROUTE_USAGE:
        return $r('app.string.title_usage');
      case ROUTE_CONNECTIONS:
        return $r('app.string.title_active_connections');
      case ROUTE_FLOW:
        return $r('app.string.title_connection_details');
      case ROUTE_ABOUT:
        return $r('app.string.title_about');
      default:
        return 'VelaLink';
    }
  }

  private routeScroller(name: string): Scroller {
    switch (name) {
      case ROUTE_IMPORT:
        return importScroller;
      case ROUTE_PREVIEW:
        return previewScroller;
      case ROUTE_MANAGE:
        return manageScroller;
      case ROUTE_ORDER:
        return orderScroller;
      case ROUTE_PROFILE:
        return profileScroller;
      case ROUTE_NODES:
        return nodesScroller;
      case ROUTE_GROUPS:
        return groupsScroller;
      case ROUTE_TUN:
        return tunScroller;
      case ROUTE_APPS:
        return appsScroller;
      case ROUTE_DIAGNOSTICS:
        return diagnosticsScroller;
      case ROUTE_LOGS:
        return logsScroller;
      case ROUTE_DNS:
        return dnsScroller;
      case ROUTE_USAGE:
        return usageScroller;
      case ROUTE_CONNECTIONS:
        return activeConnectionsScroller;
      case ROUTE_FLOW:
        return flowScroller;
      case ROUTE_ABOUT:
        return aboutScroller;
      default:
        return homeScroller;
    }
  }

  private profileId(params: Object): string {
    return (params as ProfileRoute).id;
  }

  private profileIndex(params: Object): number {
    return (params as ProfileRoute).index;
  }

  private nodeId(params: Object): string {
    return (params as NodeRoute).id;
  }

  private nodeMode(params: Object): string {
    return (params as NodeRoute).mode;
  }

  private nodeTitle(params: Object): ResourceStr {
    const mode = this.nodeMode(params);
    if (mode === NODE_MODE_SELECT) {
      return $r('app.string.title_node_select');
    }
    return mode === NODE_MODE_SPEED ? $r('app.string.action_probe_nodes') : $r('app.string.title_nodes');
  }

  private nodeTitleBar(params: Object): HdsNavigationTitleBarOptions {
    const title = this.nodeTitle(params);
    const menu = [this.probeMenu(this.nodeProfile(params))];
    if (this.nodeMode(params) !== NODE_MODE_SELECT) {
      return pageTitleBar(title, menu);
    }
    const selected = this.settings.nodeStrategy ?? NODE_MANUAL;
    menu.unshift(textMenu(nodeStrategyLabel(selected), () => {
      this.openNodeStrategyMenu();
    }, NODE_STRATEGY_MENU, this.busy.length === 0));
    return pageTitleBar(title, menu, true);
  }

  private nodeProfile(params: Object): ProfileInfo | undefined {
    return this.profiles.find((profile: ProfileInfo) => profile.id === this.nodeId(params)) ??
      this.activeProfile ?? this.profiles[0];
  }

  private probeMenu(profile: ProfileInfo | undefined): HdsNavigationMenuItemOptions {
    return iconMenu($r('sys.symbol.performance'), '全部节点测速', () => {
      if (profile && this.busy.length === 0) {
        const command: NodeProbeCommand = { id: profile.id, index: -1, text: '' };
        this.runVpnAction('probe', JSON.stringify(command));
      }
    }, this.busy.length === 0 && (profile?.nodes.length ?? 0) > 0);
  }

  private async openNodeStrategyMenu(): Promise<void> {
    const selected = this.settings.nodeStrategy ?? NODE_MANUAL;
    const choices: NodeStrategyMenuOptions = {
      selected,
      choose: (strategy: number): void => {
        if (strategy !== selected) {
          this.runVpnAction('nodeStrategy', String(strategy));
        }
      }
    };
    try {
      const ui = this.getUIContext();
      const menu = new ComponentContent(ui, wrapBuilder(nodeStrategyActions), choices);
      const style: MenuOptions = { placement: Placement.BottomRight };
      if (deviceInfo.sdkApiVersion >= 26) {
        style.systemMaterial = new uiMaterial.ImmersiveMaterial({ style: uiMaterial.ImmersiveStyle.REGULAR });
      }
      await ui.getPromptAction().openMenu(menu, { id: NODE_STRATEGY_MENU }, style);
    } catch {
      this.showToast('无法打开节点策略菜单');
    }
  }

  private flowId(params: Object): string {
    return (params as FlowRoute).id;
  }

  private importMenu(stack: NavPathStack = this.stack): HdsNavigationMenuItemOptions[] {
    if (!PlatformServices.canScan()) {
      return [];
    }
    return [iconMenu($r('sys.symbol.line_viewfinder'), $r('app.string.config_scan_qr'), () => {
      this.scan(stack);
    }, !this.scanning && !this.busy)];
  }

  private manageMenu(stack: NavPathStack): HdsNavigationMenuItemOptions[] {
    return [iconMenu($r('sys.symbol.plus'), $r('app.string.title_import'), () => {
      this.openImport(stack);
    })];
  }

  private routedProfile(route: ProfileRoute): ProfileInfo | undefined {
    return this.profiles.find((profile: ProfileInfo) => profile.id === route.id) ?? this.profiles[route.index];
  }

  private async runVpnAction(action: string, value: string): Promise<void> {
    const error = await this.runtime.action(action, value);
    if (error.length > 0) {
      this.sheets.openMessage('操作提示', error);
    }
  }

  private nodeViewOptions(): NodeViewMenuOptions {
    return {
      listView: this.nodeListView,
      showTabs: () => { this.nodeListView = false; },
      showList: () => { this.nodeListView = true; }
    };
  }

  private async openNodeViewMenu(): Promise<void> {
    try {
      const ui = this.getUIContext();
      const menu = new ComponentContent(ui, wrapBuilder(nodeViewActions), this.nodeViewOptions());
      await ui.getPromptAction().openMenu(menu, { id: NODE_VIEW_MENU }, { placement: Placement.BottomRight });
    } catch {
      this.showToast(localizedText(this.getUIContext(), $r('app.string.nodes_view_mode')));
    }
  }

  private async openProfileMenu(route: ProfileRoute, anchor: string, stack: NavPathStack): Promise<void> {
    const current = this.routedProfile(route);
    if (current === undefined) {
      return;
    }
    const ui = this.getUIContext();
    const nodeView = this.nodeViewOptions();
    const actions: ProfileMenuActions = {
      updated: $r('app.string.config_card_refreshed', current.updatedAt ? formatDate(current.updatedAt) : '—'),
      hasProviders: (current.providers?.length ?? 0) > 0,
      canRefresh: current.source === '订阅',
      listView: nodeView.listView,
      showTabs: nodeView.showTabs,
      showList: nodeView.showList,
      openSource: () => this.openProfileSource(route, 0, stack),
      openRules: () => this.openProfileSource(route, PROFILE_SOURCE_RULES, stack),
      showProviders: (): void => {
        const profile = this.routedProfile(route);
        const summary = (profile?.providers ?? []).map((provider: ProviderInfo) =>
          `${provider.name} · ${provider.count} 个节点`).join('\n');
        if (summary) {
          this.sheets.openMessage('代理集合', summary);
        }
      },
      refresh: (): void => {
        const profile = this.routedProfile(route);
        if (profile?.source === '订阅') {
          this.runVpnAction('refresh', profile.id);
        }
      },
      use: (): void => {
        const profile = this.routedProfile(route);
        if (profile !== undefined) {
          const command: NodeSelectCommand = { id: profile.id, index: profile.selected };
          this.runVpnAction('select', JSON.stringify(command));
        }
      },
      rename: (): void => {
        const profile = this.routedProfile(route);
        if (profile !== undefined) {
          this.sheets.openRename(profile);
        }
      }
    };
    try {
      const content = new ComponentContent(ui, wrapBuilder(profileActions), actions);
      await ui.getPromptAction().openMenu(content, { id: anchor }, { placement: Placement.BottomRight });
    } catch {
      this.showToast('无法打开配置菜单');
    }
  }

  private openProfileSource(route: ProfileRoute, section: number, stack: NavPathStack): void {
    const profile = this.routedProfile(route);
    if (profile !== undefined) {
      const source: ProfileRoute = { id: profile.id, index: route.index, section };
      stack.pushPath(new NavPathInfo(ROUTE_PROFILE_SOURCE, source), true);
    }
  }

  private async openProfileShare(route: ProfileRoute, anchor: string): Promise<void> {
    const profile = this.routedProfile(route);
    if (!profile || this.preparingShare) {
      return;
    }
    const ui = this.getUIContext();
    const actions: ProfileShareActions = {
      hasLink: profile.source === '订阅',
      link: () => { this.shareProfile(profile, 'link'); },
      original: () => { this.shareProfile(profile, 'original'); },
      qr: () => { this.shareProfile(profile, 'qr'); }
    };
    try {
      const content = new ComponentContent(ui, wrapBuilder(profileShareActions), actions);
      await ui.getPromptAction().openMenu(content, { id: anchor }, { placement: Placement.BottomRight });
    } catch {
      this.showToast('无法打开分享选项');
    }
  }

  private async shareProfile(profile: ProfileInfo, kind: string): Promise<void> {
    const context = this.hostContext();
    if (!context || this.preparingShare) {
      return;
    }
    this.preparingShare = true;
    try {
      const source = await this.runtime.readProfileSource(profile.id);
      const subscription = /^https?:\/\//i.test(source.subscription) ? source.subscription.trim() : '';
      let error = '';
      if (kind === 'link') {
        if (!subscription) {
          throw new Error('该配置没有可分享的订阅链接');
        }
        error = await PlatformServices.shareLink(context, source.title, subscription);
      } else {
        if (kind === 'qr' && subscription && await this.tryShowProfileQr(source.title, subscription)) {
          return;
        }
        const text = util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(new Uint8Array(source.bytes));
        if (kind === 'qr' && !subscription && await this.tryShowProfileQr(source.title, text.trim())) {
          return;
        }
        if (kind === 'qr') {
          this.showToast(localizedText(this.getUIContext(), $r('app.string.config_qr_file_fallback')));
        }
        error = await PlatformServices.shareFile(context, profileDocumentName(source.title, profileDocumentSuffix(text)),
          source.bytes);
      }
      if (error) {
        this.showToast(error);
      }
    } catch (error) {
      this.showToast((error as Error).message || '无法分享配置');
    } finally {
      this.preparingShare = false;
    }
  }

  private async tryShowProfileQr(title: string, value: string): Promise<boolean> {
    if (value.length > SINGLE_QR_MAX_BYTES) {
      return false;
    }
    const bytes = new util.TextEncoder().encodeInto(value);
    if (bytes.byteLength > SINGLE_QR_MAX_BYTES) {
      return false;
    }
    if (bytes.byteLength === 0) {
      throw new Error(localizedText(this.getUIContext(), $r('app.string.config_qr_bad_content')));
    }
    const qr = await this.renderProfileQr(value, bytes);
    this.clearProfileQr();
    this.showMessageSheet(localizedText(this.getUIContext(), $r('app.string.config_scan_import')), title);
    this.sheetPrimaryLabel = '';
    this.sheetKind = 'profileQr';
    this.shareQrImage = qr;
    return true;
  }

  private async renderProfileQr(value: string, bytes: Uint8Array): Promise<image.PixelMap> {
    const options: generateBarcode.CreateOptions = {
      scanType: scanCore.ScanType.QR_CODE,
      width: 800,
      height: 800,
      margin: 8,
      level: generateBarcode.ErrorCorrectionLevel.LEVEL_M
    };
    try {
      if (bytes.byteLength <= 512) {
        return await generateBarcode.createBarcode(value, options);
      }
      return await generateBarcode.createBarcode(bytes.buffer, options);
    } catch {
      throw new Error(localizedText(this.getUIContext(), $r('app.string.config_qr_generation_failed')));
    }
  }

  private clearProfileQr(): void {
    const previous = this.shareQrImage;
    this.shareQrImage = undefined;
    previous?.release().catch(() => {});
  }

  private profileMenu(route: ProfileRoute, stack: NavPathStack): HdsNavigationMenuItemOptions[] {
    const profile = this.routedProfile(route);
    const anchor = 'profile-actions-' + route.id;
    const shareAnchor = 'profile-share-' + route.id;
    return [
      this.probeMenu(profile),
      iconMenu($r('sys.symbol.share'), $r('app.string.config_share'), () => {
        this.openProfileShare(route, shareAnchor);
      }, profile !== undefined && !this.preparingShare && !this.busy, shareAnchor),
      iconMenu($r('sys.symbol.more'), $r('app.string.config_more_actions'), () => {
        this.openProfileMenu(route, anchor, stack);
      }, profile !== undefined && this.busy.length === 0, anchor)
    ];
  }

  @Builder
  destination(name: string, params: Object) {
    if (name === ROUTE_SHELL) {
      HdsNavDestination() {
        ShellTabs({
          selectedTab: $selectedTab,
          windowWidth: this.windowWidth,
          shortWindow: this.windowHeight > 0 && this.windowHeight < SHORT_WINDOW_HEIGHT,
          visible: this.shellVisible,
          splitRoutes: () => { this.routesPane() },
          connectionDetail: () => { this.connectionsPane() },
          onOpenConnectionDetail: (route: string) => { this.openOverviewDetail(this.connectionsStack, route); },
          settingsStack: this.settingsStack,
          settingsChildStack: this.settingsChildStack,
          settingsChildDetail: () => { this.settingsChildPane() },
          settingsDetail: () => { this.settingsPane() },
          onExit: (): void => {
            this.handleBack(true);
          }
        })
      }
      .hideTitleBar(false)
      .hideBackButton(true)
      .titleBar(this.shellTitleBar())
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([this.currentScroller()])
      .backgroundColor(BACKGROUND)
      .onShown(() => { this.shellVisible = true; })
      .onHidden(() => { this.shellVisible = false; })
      .onBackPressed(() => this.handleShellBack())
    } else {
      this.pageDestination(name, params, this.stack)
    }
  }

  @Builder
  routesPane() {
    HdsNavigation(this.routesStack) {
      Column() {
        RoutesPage({ bottomInset: PAGE_BOTTOM_INSET, focusedProfileId: this.focusedRoutesId(),
          onOpenDetail: (route: ProfileRoute) => { this.openOverviewDetail(this.routesStack, ROUTE_PROFILE, route); } })
      }
      .width('100%').height('100%')
      .onSizeChange((_previous: SizeOptions, size: SizeOptions) => { this.routesListWidth = Number(size.width); })
    }
    .mode(NavigationMode.Split)
    .hideTitleBar(true)
    .hideNavBar(false)
    .navBarWidth(this.minRoutesListWidth())
    .navBarWidthRange({ minWidth: this.minRoutesListWidth(), maxWidth: PAGE_MAX_WIDTH })
    .minContentWidth(320)
    .splitPlaceholder(this.routesPlaceholderContent)
    .navDestination(this.routesDestination)
    .width('100%').height('100%')
    .backgroundColor(BACKGROUND)
  }

  @Builder
  routesDestination(name: string, params: Object) {
    if (name === ROUTE_ROUTES_ROOT) {
      HdsNavDestination() {
        SettingsRouteContent({
          name: this.routesRootProfile === undefined ? ROUTE_MANAGE : ROUTE_PROFILE,
          routeStack: this.routesStack,
          profileId: this.routesRootProfile?.id ?? '',
          profileIndex: this.routesRootProfile?.index ?? 0
        })
      }
      .hideTitleBar(false)
      .hideBackButton(true)
      .titleBar(this.routesRootTitleBar())
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([this.routesRootProfile === undefined ? manageScroller : profileScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handleBack())
    } else {
      this.pageDestination(name, params, this.routesStack)
    }
  }

  @Builder
  connectionsPane() {
    HdsNavigation(this.connectionsStack) {
      Column() {
        EmptyState({ artwork: $r('app.media.empty_connections'), title: $r('app.string.connections_select_section'), compact: true })
      }
      .width('100%').height('100%').justifyContent(FlexAlign.Center)
    }
    .mode(NavigationMode.Stack)
    .hideTitleBar(true)
    .navDestination(this.connectionsDestination)
    .width('100%').height('100%')
    .backgroundColor(BACKGROUND)
  }

  @Builder
  connectionsDestination(name: string, params: Object) {
    this.pageDestination(name, params, this.connectionsStack)
  }

  @Builder
  settingsPane() {
    HdsNavigation(this.settingsStack) {
      Column() {
        EmptyState({ title: $r('app.string.settings_select'), compact: true })
      }
      .width('100%').height('100%').justifyContent(FlexAlign.Center)
    }
    .mode(NavigationMode.Stack)
    .hideTitleBar(true)
    .hideNavBar(false)
    .navDestination(this.settingsDestination)
    .width('100%').height('100%')
    .backgroundColor(BACKGROUND)
  }

  @Builder
  settingsChildPane() {
    HdsNavigation(this.settingsChildStack) {}
      .mode(NavigationMode.Stack)
      .hideTitleBar(true)
      .hideNavBar(true)
      .navDestination(this.settingsChildDestination)
      .width('100%').height('100%')
      .backgroundColor(BACKGROUND)
  }

  @Builder
  settingsDestination(name: string, params: Object) {
    this.pageDestination(name, params, this.settingsStack)
  }

  @Builder
  settingsChildDestination(name: string, params: Object) {
    this.pageDestination(name, params, this.settingsChildStack)
  }

  private subpageStack(stack: NavPathStack): NavPathStack {
    return stack === this.settingsStack ? this.settingsChildStack : stack;
  }

  private hidePageBackButton(stack: NavPathStack): boolean {
    return (stack === this.routesStack && this.routesDepth <= 1) ||
      (stack === this.connectionsStack && this.connectionsDepth <= 1) ||
      stack === this.settingsStack || (stack === this.settingsChildStack &&
      this.settingsChildDepth <= 1 && canShowSettingsChildAlongsideParent(this.windowWidth));
  }

  @Builder
  pageDestination(name: string, params: Object, stack: NavPathStack) {
    if (name === ROUTE_IMPORT) {
      HdsNavDestination() {
        SettingsRouteContent({ name: name, routeStack: stack })
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar($r('app.string.title_import'), this.importMenu(stack)))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([importScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_PREVIEW) {
      HdsNavDestination() {
        SettingsRouteContent({ name: name, routeStack: stack })
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar($r('app.string.title_preview')))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([previewScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => {
        if (this.sheetVisible) {
          this.sheetVisible = false;
          return true;
        }
        this.discardPreview(stack);
        return true;
      })
    } else if (name === ROUTE_MANAGE) {
      HdsNavDestination() {
        SettingsRouteContent({ name: name, routeStack: this.subpageStack(stack) })
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar($r('app.string.title_manage'), this.manageMenu(this.subpageStack(stack))))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([manageScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_ORDER) {
      HdsNavDestination() {
        ProfileOrderPage()
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar($r('app.string.title_order')))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([orderScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_PROFILE) {
      HdsNavDestination() {
        SettingsRouteContent({ name: name, routeStack: stack, profileId: this.profileId(params),
          profileIndex: this.profileIndex(params) })
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar($r('app.string.title_profile'), this.profileMenu(params as ProfileRoute, stack)))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([profileScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_PROFILE_SOURCE) {
      HdsNavDestination() {
        Row() {
          ProfileSourcePage({ profileId: this.profileId(params), initialSection: (params as ProfileRoute).section ?? 0 })
        }
        .width('100%').height('100%').justifyContent(FlexAlign.Center)
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar($r('app.string.title_source')))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([profileSourceScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_NODES) {
      HdsNavDestination() {
        NodeSearchPage({ nodeProfileId: this.nodeId(params), mode: this.nodeMode(params) })
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(this.nodeTitleBar(params))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([nodesScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_GROUPS) {
      HdsNavDestination() {
        ProxyGroupsPage({ groupProfileId: this.nodeId(params) })
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar($r('app.string.title_groups'), [
        this.probeMenu(this.nodeProfile(params)),
        iconMenu($r('sys.symbol.more'), $r('app.string.config_more_actions'), () => {
          this.openNodeViewMenu();
        }, true, NODE_VIEW_MENU)
      ]))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([groupsScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_TUN) {
      HdsNavDestination() {
        TunPage()
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar('TUN'))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([tunScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_CORE_TOOLS) {
      HdsNavDestination() {
        CoreToolsPage({ initialSection: (params as CoreToolsRoute | null)?.section ?? 0 })
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar($r('app.string.title_core_tools')))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([coreToolsScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_DNS) {
      HdsNavDestination() {
        SettingsRouteContent({ name: name, routeStack: this.subpageStack(stack) })
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar('DNS'))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([dnsScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_APPS) {
      HdsNavDestination() {
        AppSplitPage()
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar($r('app.string.title_apps')))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([appsScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_DIAGNOSTICS) {
      HdsNavDestination() {
        DiagnosticsPage()
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar($r('app.string.title_diagnostics')))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([diagnosticsScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_SUBSCRIPTIONS) {
      HdsNavDestination() {
        SubscriptionSettingsPage()
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar($r('app.string.settings_auto_update')))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([subscriptionsScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_LOGS) {
      HdsNavDestination() {
        LogsPage({ active: stack === this.stack || (this.shellVisible && this.selectedTab === 3 && this.hasOverviewPane()) })
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar($r('app.string.title_logs')))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([logsScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_USAGE) {
      HdsNavDestination() {
        UsagePage()
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar($r('app.string.title_usage')))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([usageScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_CONNECTIONS) {
      HdsNavDestination() {
        SettingsRouteContent({ name: name, routeStack: stack })
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar($r('app.string.title_active_connections')))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([activeConnectionsScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_FLOW) {
      HdsNavDestination() {
        ConnectionDetailPage({ flowId: this.flowId(params) })
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar($r('app.string.title_connection_details')))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([flowScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_BACKUP) {
      HdsNavDestination() {
        ProfileBackupPage({ stack: this.subpageStack(stack) })
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar($r('app.string.title_backup')))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([backupScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_WEBDAV) {
      HdsNavDestination() {
        WebDavProfilePage({ profileId: (params as WebDavRoute).id, stack: stack })
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar($r('app.string.webdav_connection')))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([webDavScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_THEME) {
      HdsNavDestination() {
        ThemeSettingsPage()
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar($r('app.string.title_theme')))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([themeScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else if (name === ROUTE_ABOUT) {
      HdsNavDestination() {
        AboutPage()
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar($r('app.string.title_about')))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([aboutScroller])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    } else {
      HdsNavDestination() {
        PlaceholderPage({ title: this.routeTitle(name) })
      }
      .hideTitleBar(false)
      .hideBackButton(this.hidePageBackButton(stack))
      .titleBar(pageTitleBar(this.routeTitle(name)))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([this.routeScroller(name)])
      .backgroundColor(BACKGROUND)
      .onBackPressed(() => this.handlePageBack(stack))
    }
  }

  @Builder
  mainNavigation() {
    HdsNavigation(this.stack) {}
      .mode(NavigationMode.Stack)
      .hideTitleBar(true)
      .hideNavBar(true)
      .navDestination(this.destination)
      .width('100%')
      .height('100%')
      .onSizeChange((_previous: SizeOptions, size: SizeOptions) => {
        const hadOverviewPane = this.hasOverviewPane();
        this.windowWidth = Number(size.width);
        this.windowHeight = Number(size.height);
        if (hadOverviewPane !== this.hasOverviewPane()) {
          this.stack.disableAnimation(this.hasOverviewPane());
        }
        this.pageContentWidth = this.windowWidth >= SIDE_NAV_MIN_WIDTH ? WIDE_TEXT_MAX_WIDTH : PAGE_MAX_WIDTH;
      })
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
      .backgroundColor(BACKGROUND)
      .bindSheet($$this.sheetVisible, this.sheetBuilder(), this.sheetOptions())
      .onAppear(() => this.start())
  }

  build() {
    Stack() {
      if (this.agreementAccepted) {
        this.mainNavigation()
      } else {
        AgreementGate({ onAccept: () => this.confirmAgreement() })
      }
    }
    .width('100%').height('100%').backgroundColor(BACKGROUND)
  }
}
