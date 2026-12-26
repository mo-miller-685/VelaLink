import { deviceInfo } from '@kit.BasicServicesKit';
import { GroupSelectCommand, NodeProbeCommand, NodeSelectCommand, SheetController } from '../model/SheetModels';
import { VpnRuntime } from '../model/VpnRuntime';
import { latency } from '../ui/Format';
import { profileScroller } from '../ui/NavigationScrollers';
import { BACKGROUND, INK, LINE, MUTED, PAGE_BOTTOM_INSET, PAGE_PADDING, PAGE_TOP_PADDING, PRIMARY, SIDE_NAV_MIN_WIDTH,
  SURFACE, SURFACE_2 } from '../ui/Theme';
import { ProfileInfo, ProxyGroupInfo, VpnStatus } from '../vpn/VpnFiles';
import { NodeRow } from './NodeRow';
import { EmptyState } from './PagePatterns';
import { NodeChip } from './ProfileCard';
import { nodeDisplayName } from '../services/NodeCountries';

const PAGE_SIZE = 30;
const GROUP_PAGE_SIZE = 12;
const FILTERS: string[] = ['全部状态', '可用', '未通过', '未测速'];
const SELECTABLE_GROUPS: string[] = ['select', 'url-test', 'fallback'];
const NODE_DETAIL_MIN_WIDTH: number = 520;

function groupType(type: string): string {
  switch (type) {
    case 'select': return '手动选择';
    case 'url-test': return '自动测速';
    case 'fallback': return '故障转移';
    case 'load-balance': return '负载均衡';
    default: return type;
  }
}

@Component
export struct ProfileNodes {
  @Consume('appPageContentWidth') private pageContentWidth: number;
  @Consume('appWindowWidth') private windowWidth: number;
  @Prop @Watch('profileChanged') profile: ProfileInfo;
  @Prop showGroups: boolean = false;
  @Prop stickySearch: boolean = false;
  @Prop showDetailHeader: boolean = false;
  listScroller: Scroller = profileScroller;
  @Prop selectedText: string = '当前节点';
  @BuilderParam detailHeader: () => void = this.emptyHeader;
  @Consume('vpnDelays') delays: Record<string, number>;
  @Consume('vpnRuntime') runtime: VpnRuntime;
  @Consume('vpnBusy') busy: string;
  @Consume('sheetController') sheets: SheetController;
  @Consume('vpnActiveProfile') @Watch('sessionChanged') activeProfile: ProfileInfo | undefined;
  @Consume('vpnFamily') @Watch('sessionChanged') family: number;
  @Consume('vpnPolicy') @Watch('sessionChanged') policy: number;
  @Consume('vpnStatus') @Watch('sessionChanged') status: VpnStatus;
  @StorageLink('nodeListView') @Watch('viewChanged') private listView: boolean = false;
  @State private query: string = '';
  @State private filter: number = 0;
  @State private filterOpen: boolean = false;
  @State private flat: boolean = false;
  @State private groupName: string = '';
  @State private expandedGroup: string = '';
  @State private detailName: string = '';
  @State private detailGroupName: string = '';
  @State private contentWidth: number = 0;
  @State private nodeTypes: Record<string, string> = {};
  @State private limit: number = PAGE_SIZE;
  @State private groupLimits: Map<string, number> = new Map();
  @State private liveGroups: ProxyGroupInfo[] | undefined = undefined;
  @State private groupError: string = '';
  @State private liveSession: string = '';
  @State private loadingGroups: boolean = false;
  @State private scopeStripWidth: number = 0;
  @State private scopeViewportWidth: number = 0;
  @State private scopeContentWidth: number = 0;
  @State private scopeOffset: number = 0;
  private scopeScroller: Scroller = new Scroller();
  private currentProfile: string = '';
  private visible: boolean = false;

  aboutToAppear(): void {
    this.visible = true;
    this.profileChanged();
  }

  aboutToDisappear(): void {
    this.visible = false;
  }

  private profileChanged(): void {
    if (this.currentProfile !== this.profile.id) {
      this.currentProfile = this.profile.id;
      const firstGroup = this.profile.groups?.[0]?.name ?? '';
      this.chooseScope(false, firstGroup);
      this.expandedGroup = firstGroup;
      this.detailName = '';
      this.liveSession = '';
      this.liveGroups = undefined;
      this.groupError = '';
      this.nodeTypes = this.profile.nodeTypes ?? {};
      if (this.showGroups && this.profile.nodeTypes === undefined && this.currentProfile) {
        const id = this.currentProfile;
        this.runtime.readNodeTypes(id).then((types: Record<string, string>) => {
          if (this.visible && this.currentProfile === id) {
            this.nodeTypes = types;
          }
        }).catch(() => {});
      }
    }
    this.sessionChanged();
  }

  private sessionChanged(): void {
    const session = this.showGroups && this.status.phase === 'connected' && this.family === 0 && this.policy !== 2 &&
      this.activeProfile?.id === this.profile.id && (this.profile.groups?.length ?? 0) > 0 ? this.status.id : '';
    if (session !== this.liveSession) {
      this.liveSession = session;
      this.liveGroups = undefined;
      this.groupError = '';
      if (session && this.visible) {
        this.refreshGroups(false);
      }
    }
  }

  private async refreshGroups(showError: boolean): Promise<void> {
    if (!this.liveSession || this.loadingGroups) {
      return;
    }
    const session = this.liveSession;
    const id = this.profile.id;
    this.loadingGroups = true;
    try {
      const result = await this.runtime.coreOperation('groups', id);
      if (this.visible && session === this.liveSession && id === this.profile.id) {
        if (!result.error) {
          this.liveGroups = result.groups ?? [];
          this.groupError = '';
          if (this.groupName && !this.groups().some((group: ProxyGroupInfo) => group.name === this.groupName)) {
            this.chooseScope(false);
          }
        } else if (showError) {
          this.groupError = result.error;
        }
      }
    } finally {
      this.loadingGroups = false;
    }
  }

  private groups(): ProxyGroupInfo[] {
    return this.showGroups ? this.liveGroups ?? this.profile.groups ?? [] : [];
  }

  private grouped(): boolean {
    return !this.flat && this.groups().length > 0;
  }

  private detailAlongside(): boolean {
    return this.showGroups && this.contentWidth >= NODE_DETAIL_MIN_WIDTH;
  }

  private detailVisible(): boolean {
    return this.detailAlongside() && this.detailName.length > 0;
  }

  private detailWidth(): number {
    return Math.min(336, Math.max(228, this.contentWidth * 0.28));
  }

  private listContentWidth(): number {
    return this.detailAlongside() ? this.contentWidth - (this.detailVisible() ? this.detailWidth() : 0) :
      this.pageContentWidth;
  }

  private showNode(name: string, group?: ProxyGroupInfo): void {
    if (this.detailAlongside()) {
      this.detailName = name;
      this.detailGroupName = group?.name ?? '';
    } else if (group !== undefined) {
      this.selectMember(group, name);
    } else {
      this.selectNode(name);
    }
  }

  private detailGroup(): ProxyGroupInfo | undefined {
    return this.groups().find((group: ProxyGroupInfo) => group.name === this.detailGroupName);
  }

  private detailSelected(): boolean {
    const group = this.detailGroup();
    return this.detailName === (group !== undefined ? this.groupMember(group) : this.profile.nodes[this.profile.selected]);
  }

  private useDetailNode(): void {
    const group = this.detailGroup();
    if (group !== undefined) {
      this.selectMember(group, this.detailName);
    } else if (!this.detailGroupName) {
      this.selectNode(this.detailName);
    }
  }

  private canUseDetailNode(): boolean {
    const group = this.detailGroup();
    return !this.busy && !this.detailSelected() && (group !== undefined ?
      group.members.includes(this.detailName) && this.canSelectGroup(group) :
      !this.detailGroupName && this.profile.nodes.includes(this.detailName));
  }

  private protocol(name: string): string {
    return (this.nodeTypes[name] ?? '').toUpperCase();
  }

  private viewChanged(): void {
    if (this.listView) {
      this.expandedGroup = this.groupName || this.groups()[0]?.name || '';
    }
    this.chooseScope(false, this.expandedGroup);
  }

  private chooseScope(flat: boolean, groupName: string = ''): void {
    this.flat = flat;
    this.groupName = groupName;
    this.limit = PAGE_SIZE;
    this.groupLimits.clear();
    this.filterOpen = false;
  }

  private matchesStatus(name: string): boolean {
    const delay = this.delays[this.profile.id + ':' + name];
    switch (this.filter) {
      case 1: return delay > 0;
      case 2: return delay <= 0;
      case 3: return delay === undefined && this.profile.nodes.includes(name);
      default: return true;
    }
  }

  private filteredNodes(): string[] {
    const query = this.query.trim().toLowerCase();
    return this.profile.nodes.filter((name: string) => name.toLowerCase().includes(query) && this.matchesStatus(name));
  }

  private filteredMembers(group: ProxyGroupInfo): string[] {
    const query = this.query.trim().toLowerCase();
    const groupMatches = group.name.toLowerCase().includes(query);
    return group.members.filter((name: string) =>
      (groupMatches || name.toLowerCase().includes(query)) && this.matchesStatus(name));
  }

  private filteredGroups(): ProxyGroupInfo[] {
    return this.groups().filter((group: ProxyGroupInfo) =>
      (this.listView || !this.groupName || group.name === this.groupName) &&
      ((!this.query.trim() && this.filter === 0) || this.filteredMembers(group).length > 0));
  }

  private groupMember(group: ProxyGroupInfo): string {
    if (group.now) {
      return group.now;
    }
    if (group.selected && group.members.includes(group.selected)) {
      return group.selected;
    }
    const chosen = this.profile.groupSelections?.[group.name];
    if (chosen && chosen !== group.members[0] && group.members.includes(chosen)) {
      return chosen;
    }
    return group.type === 'select' ? group.members[0] ?? '' : '';
  }

  private groupLimit(group: ProxyGroupInfo): number {
    return this.groupLimits.get(group.name) ?? (!this.listView && this.groupName ? PAGE_SIZE : GROUP_PAGE_SIZE);
  }

  private canSelectGroup(group: ProxyGroupInfo): boolean {
    return this.family === 0 && SELECTABLE_GROUPS.includes(group.type);
  }

  private async selectNode(name: string): Promise<void> {
    const index = this.profile.nodes.indexOf(name);
    if (index < 0 || this.busy.length > 0) {
      return;
    }
    const command: NodeSelectCommand = { id: this.profile.id, index };
    const error = await this.runtime.action('select', JSON.stringify(command));
    if (error) {
      this.sheets.openMessage('节点选择', error);
    }
  }

  private async selectMember(group: ProxyGroupInfo, member: string): Promise<void> {
    if (this.busy || !this.canSelectGroup(group)) {
      return;
    }
    const command: GroupSelectCommand = { id: this.profile.id, group: group.name, member };
    const error = await this.runtime.action('selectGroup', JSON.stringify(command));
    if (error) {
      this.sheets.openMessage('代理组', error);
    } else if (this.liveSession) {
      await this.refreshGroups(true);
    }
  }

  private async probe(name: string): Promise<void> {
    const index = this.profile.nodes.indexOf(name);
    if (index < 0 || this.busy) {
      return;
    }
    const command: NodeProbeCommand = { id: this.profile.id, index, text: '' };
    const error = await this.runtime.action('probe', JSON.stringify(command));
    if (error) {
      this.sheets.openMessage('节点测速', error);
    }
  }

  @Builder
  filterMenu() {
    Menu() {
      MenuItemGroup({ header: '测速结果' }) {
        ForEach(FILTERS, (label: string, index: number) => {
          MenuItem({ content: label }).selected(this.filter === index).selectIcon(true).onClick(() => {
            this.filter = index;
            this.limit = PAGE_SIZE;
            this.groupLimits.clear();
            this.filterOpen = false;
          })
        }, (label: string) => label)
      }
    }
  }

  @Builder
  nodeControls() {
    Row({ space: 8 }) {
      Search({ value: this.query, placeholder: this.grouped() ? $r('app.string.search_groups_or_nodes') :
        $r('app.string.search_nodes') })
        .height(44).layoutWeight(1).textFont({ size: 14 })
        .backgroundColor(SURFACE_2).borderRadius(14)
        .onChange((value: string) => {
          this.query = value;
          this.limit = PAGE_SIZE;
          this.groupLimits.clear();
        })
      if (this.showGroups && this.listView && this.groups().length > 0) {
        Button(this.flat ? $r('app.string.nodes_view_groups') : $r('app.string.config_nodes'))
          .height(40).fontSize(13).padding({ left: 10, right: 10 }).fontColor(PRIMARY).backgroundColor(SURFACE_2)
          .onClick(() => { this.chooseScope(!this.flat); })
      }
      Button() {
        SymbolGlyph($r('sys.symbol.slider_horizontal_2')).fontSize(20)
          .fontColor([this.filter ? PRIMARY : MUTED])
      }
      .id('profile-node-classification')
      .width(44).height(44).padding(0).backgroundColor(Color.Transparent)
      .accessibilityText('筛选测速结果，' + FILTERS[this.filter])
      .onClick(() => { this.filterOpen = true; })
      .bindContextMenu(this.filterOpen, this.filterMenu, {
        placement: Placement.BottomRight,
        onDisappear: () => { this.filterOpen = false; }
      })
      if (this.liveSession) {
        Button() {
          SymbolGlyph($r('sys.symbol.arrow_clockwise')).fontSize(20).fontColor([MUTED])
        }
        .width(44).height(44).padding(0).backgroundColor(Color.Transparent)
        .accessibilityText('刷新代理组')
        .enabled(!this.busy && !this.loadingGroups)
        .onClick(() => { this.refreshGroups(true); })
      }
    }
    .width('100%')
  }

  @Builder
  scopeTab(label: ResourceStr, flat: boolean, name: string) {
    Button({ type: ButtonType.Capsule }) {
      Text(label).fontSize(14).fontWeight(FontWeight.Medium)
        .fontColor(this.flat === flat && this.groupName === name ? Color.White : INK)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding({ top: 8, bottom: 8, left: 14, right: 14 })
        .borderRadius(22)
        .backgroundColor(this.flat === flat && this.groupName === name ? PRIMARY : SURFACE_2)
    }
    .height(44).constraintSize({ minWidth: 50, maxWidth: 180 }).padding(0)
    .backgroundColor(Color.Transparent)
    .accessibilitySelected(this.flat === flat && this.groupName === name)
    .onClick(() => { this.chooseScope(flat, name); })
  }

  private showScopeArrows(): boolean {
    return (this.windowWidth >= SIDE_NAV_MIN_WIDTH || deviceInfo.deviceType === deviceInfo.DeviceTypes.TYPE_2IN1) &&
      this.scopeStripWidth > 0 && this.scopeContentWidth > this.scopeStripWidth + 1;
  }

  private pageScopes(direction: number): void {
    this.scopeScroller.scrollBy(direction * this.scopeViewportWidth * 0.85, 0);
  }

  @Builder
  scopeTabs() {
    Row({ space: 4 }) {
      if (this.showScopeArrows()) {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(17).fontColor([INK])
        }
        .id('profile-scopes-previous')
        .width(44).height(44).padding(0).backgroundColor(SURFACE_2)
        .accessibilityText($r('app.string.scope_previous'))
        .enabled(this.scopeOffset > 1)
        .onClick(() => { this.pageScopes(-1); })
      }

      Scroll(this.scopeScroller) {
        Row({ space: 8 }) {
          this.scopeTab($r('app.string.scope_all'), false, '')
          ForEach(this.groups(), (group: ProxyGroupInfo) => {
            this.scopeTab(group.name, false, group.name)
          }, (group: ProxyGroupInfo) => group.name)
          this.scopeTab($r('app.string.config_nodes'), true, '')
        }
        .onSizeChange((_old: SizeOptions, size: SizeOptions) => { this.scopeContentWidth = Number(size.width); })
      }
      .id('profile-scopes')
      .layoutWeight(1).height(44).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      .align(Alignment.Start)
      .onSizeChange((_old: SizeOptions, size: SizeOptions) => { this.scopeViewportWidth = Number(size.width); })
      .onDidScroll(() => { this.scopeOffset = this.scopeScroller.currentOffset().xOffset; })

      if (this.showScopeArrows()) {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(17).fontColor([INK])
        }
        .id('profile-scopes-next')
        .width(44).height(44).padding(0).backgroundColor(SURFACE_2)
        .accessibilityText($r('app.string.scope_next'))
        .enabled(this.scopeContentWidth - this.scopeViewportWidth > this.scopeOffset + 1)
        .onClick(() => { this.pageScopes(1); })
      }
    }
    .width('100%')
    .onSizeChange((_old: SizeOptions, size: SizeOptions) => { this.scopeStripWidth = Number(size.width); })
  }

  @Builder
  groupHeader(group: ProxyGroupInfo) {
    Row({ space: 10 }) {
      Column({ space: 4 }) {
        Text(group.name).fontSize(15).fontWeight(FontWeight.Medium).fontColor(INK)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        Text(groupType(group.type) + (this.groupMember(group) ? ' · ' + this.groupMember(group) : ''))
          .fontSize(12).fontColor(MUTED).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      }
      .layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text(this.filteredMembers(group).length + ' 项').fontSize(12).fontColor(MUTED)
      if (this.listView) {
        SymbolGlyph(this.groupExpanded(group) ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
          .fontSize(14).fontColor([MUTED])
      }
    }
    .width('100%').constraintSize({ minHeight: 58 }).padding({ left: 14, right: 14 })
    .accessibilityGroup(true)
    .accessibilityText(group.name + '，' + groupType(group.type) + '，' +
      this.filteredMembers(group).length + ' 项')
  }

  private groupExpanded(group: ProxyGroupInfo): boolean {
    return group.name === this.expandedGroup || !!this.query.trim() || this.filter !== 0;
  }

  @Builder
  nodeTile(name: string, group?: ProxyGroupInfo) {
    Column({ space: 2 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 5 }) {
          NodeChip({ name: name, profileId: this.profile.id })
          Text(nodeDisplayName(name)).fontSize(14).fontWeight(FontWeight.Medium).fontColor(INK)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        }
        .width('100%')
      }
      .width('100%').height(38).padding({ left: 12, right: 12 }).backgroundColor(Color.Transparent)
      .accessibilitySelected(name === (group === undefined ? this.profile.nodes[this.profile.selected] : this.groupMember(group)))
      .enabled(this.detailAlongside() || group === undefined || this.canSelectGroup(group))
      .onClick(() => { this.showNode(name, group); })
      Row({ space: 4 }) {
        Text(this.protocol(name)).fontSize(11).fontColor(MUTED).maxLines(1)
        Blank()
        if (name === (group === undefined ? this.profile.nodes[this.profile.selected] : this.groupMember(group))) {
          SymbolGlyph($r('sys.symbol.checkmark')).fontSize(14).fontColor([PRIMARY])
        }
        if (this.profile.nodes.includes(name)) {
          Button(latency(this.delays, this.profile.id, name)).fontSize(12).fontColor(PRIMARY)
            .height(40).padding({ left: 6, right: 6 }).backgroundColor(Color.Transparent)
            .accessibilityText($r('app.string.nodes_retest'))
            .onClick(() => { this.probe(name); })
        }
      }
      .width('100%').padding({ left: 12, right: 6 }).height(40)
    }
    .width('100%').borderRadius(14)
    .backgroundColor(this.detailName === name && this.detailGroupName === (group?.name ?? '') &&
      this.detailAlongside() ? SURFACE_2 : SURFACE)
    .border({ width: 1, color: LINE })
  }

  @Builder
  nodeTiles(names: string[], group?: ProxyGroupInfo) {
    GridRow({ columns: { xs: 1, sm: 2, md: 3, lg: 4, xl: 5 }, gutter: { x: 10, y: 10 },
      breakpoints: { reference: BreakpointsReference.ComponentSize, value: ['340vp', '540vp', '720vp', '920vp'] } }) {
      ForEach(names, (name: string) => {
        GridCol({ span: 1 }) {
          this.nodeTile(name, group)
        }
      }, (name: string) => name)
    }
    .width('100%')
  }

  @Builder
  groupSections() {
    Column({ space: 12 }) {
      ForEach(this.filteredGroups(), (group: ProxyGroupInfo) => {
        Column() {
          if (this.listView) {
            Button({ type: ButtonType.Normal }) {
              this.groupHeader(group)
            }
            .width('100%').padding(0).backgroundColor(Color.Transparent)
            .accessibilitySelected(this.groupExpanded(group))
            .onClick(() => { this.expandedGroup = this.expandedGroup === group.name ? '' : group.name; })
          } else {
            this.groupHeader(group)
          }
          if (this.listView && this.groupExpanded(group)) {
            ForEach(this.filteredMembers(group).slice(0, this.groupLimit(group)), (member: string) => {
              NodeRow({
                name: member,
                profileId: this.profile.id,
                protocol: this.protocol(member),
                compact: true,
                inspected: this.detailAlongside() && this.detailName === member && this.detailGroupName === group.name,
                latencyText: latency(this.delays, this.profile.id, member),
                selected: this.groupMember(group) === member,
                selectedText: this.liveGroups === undefined ? '已选择' : '正在使用',
                actionText: this.canSelectGroup(group) ? '选择组成员' : '组成员',
                canSelect: this.detailAlongside() || this.canSelectGroup(group),
                showProbe: this.profile.nodes.includes(member),
                onSelect: (): void => { this.showNode(member, group); },
                onProbe: (): void => { this.probe(member); }
              })
              .padding({ left: 14, right: 14 })
            }, (member: string) => this.profile.id + ':' + group.name + ':' + member)
          } else if (!this.listView) {
            Column() {
              this.nodeTiles(this.filteredMembers(group).slice(0, this.groupLimit(group)), group)
            }
            .width('100%').padding({ left: 12, right: 12, bottom: 12 })
          }
          if ((!this.listView || this.groupExpanded(group)) && this.filteredMembers(group).length > this.groupLimit(group)) {
            Column() {
              this.showMore('显示更多组成员', group)
            }
            .width('100%').padding({ left: 14, right: 14, bottom: 6 })
          }
        }
        .width('100%').borderRadius(16).backgroundColor(SURFACE).clip(true)
      }, (group: ProxyGroupInfo) => JSON.stringify([group.name, group.type, this.groupMember(group), group.members]))
    }
    .width('100%')
  }

  @Builder
  showMore(label: string, group?: ProxyGroupInfo) {
    Button(label).width('100%').height(44).fontSize(14).fontColor(PRIMARY).backgroundColor(SURFACE_2)
      .onClick(() => {
        if (group) {
          this.groupLimits.set(group.name, this.groupLimit(group) + PAGE_SIZE);
        } else {
          this.limit += PAGE_SIZE;
        }
      })
  }

  @Builder
  emptyHeader() {
  }

  @Builder
  nodeResults() {
    Column({ space: 10 }) {
      if (this.busy === 'probe') {
        Text('正在检测节点…').fontSize(12).fontColor(MUTED).width('100%')
      }
      if (this.grouped()) {
        if (this.groupError) {
          Text(this.groupError).fontSize(13).fontColor(MUTED).width('100%')
        }
        if (this.filteredGroups().length === 0) {
          EmptyState({ artwork: $r('app.media.empty_search'), title: $r('app.string.nodes_no_groups_match'),
            action: this.query.trim() || this.filter ? $r('app.string.action_clear_filters') : '',
            compact: true, onAction: () => { this.query = ''; this.filter = 0; } })
        }
        this.groupSections()
      } else {
        if (this.filteredNodes().length === 0) {
          EmptyState({ artwork: $r('app.media.empty_search'), title: $r('app.string.nodes_no_match'),
            action: this.query.trim() || this.filter ? $r('app.string.action_clear_filters') : '',
            compact: true, onAction: () => { this.query = ''; this.filter = 0; } })
        }
        if (this.showGroups && !this.listView) {
          this.nodeTiles(this.filteredNodes().slice(0, this.limit))
        } else {
          ForEach(this.filteredNodes().slice(0, this.limit), (name: string) => {
            NodeRow({
              name,
              profileId: this.profile.id,
              protocol: this.protocol(name),
              compact: this.showGroups,
              inspected: this.detailAlongside() && this.detailName === name && !this.detailGroupName,
              latencyText: latency(this.delays, this.profile.id, name),
              selected: this.profile.nodes[this.profile.selected] === name,
              selectedText: this.selectedText,
              onSelect: (): void => { this.showNode(name); },
              onProbe: (): void => { this.probe(name); }
            })
          }, (name: string) => this.profile.id + ':' + name)
        }
        if (this.filteredNodes().length > this.limit) {
          this.showMore('显示更多节点')
        }
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  pinnedSearch() {
    Row() {
      Column({ space: 8 }) {
        this.nodeControls()
        if (this.groups().length > 0 && !this.listView) {
          this.scopeTabs()
        }
      }
      .width('100%').constraintSize({ maxWidth: this.listContentWidth() })
      .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: 8, bottom: 8 })
    }
    .width('100%').justifyContent(FlexAlign.Center).backgroundColor(BACKGROUND)
  }

  @Builder
  profileDetailList() {
    List({ scroller: this.listScroller }) {
      if (this.showDetailHeader) {
        ListItem() {
          Column() {
            this.detailHeader()
          }
          .width('100%').constraintSize({ maxWidth: this.listContentWidth() })
          .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: PAGE_TOP_PADDING, bottom: 8 })
        }
      }
      ListItemGroup({ header: this.pinnedSearch() }) {
        ListItem() {
          Column() {
            this.nodeResults()
          }
          .width('100%').constraintSize({ maxWidth: this.listContentWidth() })
          .padding({ left: PAGE_PADDING, right: PAGE_PADDING, bottom: PAGE_BOTTOM_INSET })
        }
      }
    }
    .width('100%').height('100%').sticky(StickyStyle.Header)
    .alignListItem(ListItemAlign.Center).scrollBar(BarState.Off).backgroundColor(BACKGROUND)
  }

  @Builder
  nodeDetailPane() {
    Scroll() {
      Column({ space: 16 }) {
        Row() {
          Text($r('app.string.nodes_detail')).fontSize(18).fontWeight(FontWeight.Medium).fontColor(INK)
          Blank()
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.xmark')).fontSize(13).fontColor([MUTED])
          }
          .width(36).height(36).padding(0).backgroundColor(SURFACE_2)
          .accessibilityText($r('app.string.nodes_close_detail'))
          .onClick(() => { this.detailName = ''; })
        }
        .width('100%')
        Row({ space: 6 }) {
          NodeChip({ name: this.detailName, profileId: this.profile.id, chipSize: 28 })
          Text(nodeDisplayName(this.detailName)).fontSize(20).fontWeight(FontWeight.Medium).fontColor(INK).layoutWeight(1)
        }
        .width('100%')
        if (this.protocol(this.detailName)) {
          Text(this.protocol(this.detailName)).fontSize(13).fontColor(MUTED)
        }
        if (this.detailGroupName) {
          Text(this.detailGroupName).fontSize(13).fontColor(MUTED)
        }
        if (this.profile.nodes.includes(this.detailName)) {
          Row() {
            Text($r('app.string.nodes_delay')).fontSize(13).fontColor(MUTED)
            Blank()
            Text(latency(this.delays, this.profile.id, this.detailName)).fontSize(13).fontColor(INK)
          }
          .width('100%').height(44).padding({ left: 12, right: 12 })
          .backgroundColor(SURFACE_2).borderRadius(12)
        }
        Row({ space: 8 }) {
          Button(this.detailSelected() ? $r('app.string.nodes_selected') : $r('app.string.nodes_use'))
            .layoutWeight(1).height(44).fontSize(13).backgroundColor(PRIMARY)
            .enabled(this.canUseDetailNode())
            .onClick(() => { this.useDetailNode(); })
          if (this.profile.nodes.includes(this.detailName)) {
            Button($r('app.string.nodes_retest')).height(44).fontSize(13).fontColor(PRIMARY).backgroundColor(SURFACE_2)
              .enabled(!this.busy)
              .onClick(() => { this.probe(this.detailName); })
          }
        }
        .width('100%')
      }
      .width('100%').alignItems(HorizontalAlign.Start).padding(18)
    }
    .width(this.detailWidth()).height('100%').align(Alignment.Top)
    .backgroundColor(SURFACE).border({ width: { left: 1 }, color: LINE })
  }

  build() {
    if (this.stickySearch) {
      Row() {
        Column() { this.profileDetailList() }
        .layoutWeight(1).height('100%')
        if (this.detailVisible()) {
          this.nodeDetailPane()
        }
      }
      .width('100%').height('100%')
      .onSizeChange((_previous: SizeOptions, size: SizeOptions) => { this.contentWidth = Number(size.width); })
    } else {
      Column({ space: 10 }) {
        this.nodeControls()
        if (this.groups().length > 0) {
          this.scopeTabs()
        }
        this.nodeResults()
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }
}
