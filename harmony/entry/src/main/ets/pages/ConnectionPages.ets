import { FlowInfo, VpnStatus } from '../vpn/VpnFiles';
import { SheetController } from '../model/SheetModels';
import { FlowRoute, ROUTE_FLOW, ROUTE_USAGE } from '../model/RouteParams';
import { activeConnectionsScroller, flowScroller } from '../ui/NavigationScrollers';
import {
  BACKGROUND,
  COLUMN_GUTTER,
  BODY_SIZE,
  DETAIL_TITLE_SIZE,
  INK,
  LINE,
  MUTED,
  PAGE_BOTTOM_INSET,
  PAGE_PADDING,
  PAGE_TOP_PADDING,
  PRIMARY,
  SELECTION_SURFACE,
  SURFACE,
  SURFACE_2,
  TWO_COLUMN_MIN_WIDTH,
  WIDE_CONTENT_MAX_WIDTH
} from '../ui/Theme';
import {
  chainsLabel,
  flowRoute,
  formatBytes,
  formatClock
} from '../ui/Format';
import { DetailField, EmptyState, SectionHeading } from '../components/PagePatterns';

@Component
export struct ActiveConnectionsPage {
  @Consume('appPageContentWidth') private pageContentWidth: number;
  @Consume('vpnStatus') status: VpnStatus;
  @Consume('sheetController') sheets: SheetController;
  @Consume('appStack') stack: NavPathStack;
  @State private viewportWidth: number = 0;
  @State private selectedFlowId: string = '';
  @State query: string = '';
  @State route: string = '';
  private detailScroller: Scroller = new Scroller();

  private flows(): FlowInfo[] {
    return this.status.flows ?? [];
  }

  private filteredFlows(): FlowInfo[] {
    const search = this.query.trim().toLowerCase();
    return this.flows().filter((flow: FlowInfo) => {
      const text = (flow.host + ' ' + flow.address).toLowerCase();
      if (search.length > 0 && !text.includes(search)) {
        return false;
      }
      if (this.route.length > 0 && flowRoute(flow) !== this.route) {
        return false;
      }
      return true;
    });
  }

  private twoColumns(): boolean {
    return this.viewportWidth >= TWO_COLUMN_MIN_WIDTH;
  }

  private openFlow(flow: FlowInfo): void {
    if (this.twoColumns()) {
      this.selectedFlowId = flow.id;
      this.detailScroller.scrollEdge(Edge.Top);
      return;
    }
    const route: FlowRoute = { id: flow.id };
    this.stack.pushPath(new NavPathInfo(ROUTE_FLOW, route), true);
  }

  @Builder
  connectionList() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Search({ value: this.query, placeholder: $r('app.string.conn_search') })
          .height(44)
          .layoutWeight(1)
          .textFont({ size: 14 })
          .backgroundColor(SURFACE_2)
          .borderRadius(22)
          .onChange((value: string) => {
            this.query = value;
          })
        Select([{ value: '全部路径' }, { value: '走节点' }, { value: '直连' }])
          .selected(this.route.length === 0 ? 0 : (this.route === 'relay' ? 1 : 2))
          .value(this.route.length === 0 ? '全部路径' : (this.route === 'relay' ? '走节点' : '直连'))
          .onSelect((index: number) => {
            this.route = index === 0 ? '' : (index === 1 ? 'relay' : 'direct');
          })
      }
      .width('100%')

      Text((this.status.count ?? 0).toString() + ' 个活动连接')
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor(INK)
        .width('100%')
        .margin({ top: 8 })

      ForEach(this.filteredFlows(), (flow: FlowInfo) => {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 12 }) {
            Column({ space: 3 }) {
              Text(flow.host.length > 0 ? flow.host : flow.address)
                .fontSize(BODY_SIZE)
                .fontWeight(FontWeight.Medium)
                .fontColor(INK)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(flow.address)
                .fontSize(12)
                .fontColor(MUTED)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Text(flow.network.toUpperCase()).fontSize(12).fontColor(MUTED)
            SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(16).fontColor([MUTED])
          }
          .width('100%')
        }
        .width('100%')
        .constraintSize({ minHeight: 58 })
        .padding({ left: this.twoColumns() ? 10 : 0, right: this.twoColumns() ? 10 : 0 })
        .borderRadius(this.twoColumns() ? 8 : 0)
        .border({ width: { bottom: 1 }, color: LINE })
        .backgroundColor(this.twoColumns() && this.selectedFlowId === flow.id ? SELECTION_SURFACE : Color.Transparent)
        .accessibilitySelected(this.twoColumns() && this.selectedFlowId === flow.id)
        .onClick(() => {
          this.openFlow(flow);
        })
      }, (flow: FlowInfo) => flow.id)

      if (this.flows().length === 0) {
        EmptyState({ artwork: $r('app.media.empty_connections'), title: $r('app.string.connections_empty_title'), detail: $r('app.string.connections_empty_detail'),
          action: $r('app.string.title_usage'),
          onAction: () => { this.stack.pushPath(new NavPathInfo(ROUTE_USAGE, null), true); } })
      } else if (this.filteredFlows().length === 0) {
        EmptyState({ artwork: $r('app.media.empty_search'), title: $r('app.string.connections_no_match'),
          detail: $r('app.string.connections_no_match_detail'), action: $r('app.string.action_clear_filters'),
          onAction: () => { this.query = ''; this.route = ''; } })
      } else if ((this.status.count ?? 0) > this.flows().length) {
        Text($r('app.string.conn_list_limit')).fontSize(12).fontColor(MUTED).width('100%')
      }

      if (this.flows().length > 0) {
        Button($r('app.string.conn_close_all')).height(44).fontSize(14).fontColor('#A5223A')
          .backgroundColor(Color.Transparent).margin({ top: 8 })
          .onClick(() => { this.sheets.openClose('*', '终止全部连接'); })
      }
    }
    .width('100%')
    .padding({
      left: this.twoColumns() ? 0 : PAGE_PADDING,
      right: this.twoColumns() ? 0 : PAGE_PADDING,
      top: PAGE_TOP_PADDING,
      bottom: PAGE_BOTTOM_INSET
    })
  }

  build() {
    Row() {
      Row({ space: COLUMN_GUTTER }) {
        Scroll(activeConnectionsScroller) {
          this.connectionList()
        }
        .layoutWeight(1)
        .height('100%')
        .align(Alignment.Top)
        .scrollBar(this.twoColumns() ? BarState.Auto : BarState.Off)

        if (this.twoColumns()) {
          Scroll(this.detailScroller) {
            Column({ space: 12 }) {
              if (this.selectedFlowId.length > 0) {
                ConnectionDetailContent({ flowId: this.selectedFlowId })
              } else {
                EmptyState({ artwork: $r('app.media.empty_connections'), title: $r('app.string.conn_select'), compact: true })
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding({ left: 16 })
            .border({ width: { left: 1 }, color: LINE })
            .margin({ top: PAGE_TOP_PADDING, bottom: PAGE_BOTTOM_INSET })
          }
          .layoutWeight(1)
          .height('100%')
          .align(Alignment.Top)
          .scrollBar(BarState.Auto)
        }
      }
      .width('100%')
      .height('100%')
      .constraintSize({ maxWidth: this.twoColumns() ? WIDE_CONTENT_MAX_WIDTH : this.pageContentWidth })
      .padding({ left: this.twoColumns() ? PAGE_PADDING : 0, right: this.twoColumns() ? PAGE_PADDING : 0 })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor(BACKGROUND)
    .onSizeChange((_previous: SizeOptions, size: SizeOptions) => { this.viewportWidth = Number(size.width); })
  }
}

@Component
struct ConnectionDetailContent {
  @Prop flowId: string = '';
  @Consume('vpnStatus') status: VpnStatus;
  @Consume('sheetController') sheets: SheetController;

  private flow(): FlowInfo | undefined {
    return (this.status.flows ?? []).find((item: FlowInfo) => item.id === this.flowId);
  }

  @Builder
  details() {
    Text(this.flow()?.host || this.flow()?.address || '—').fontSize(DETAIL_TITLE_SIZE)
      .fontWeight(FontWeight.Medium).fontColor(INK).width('100%').wordBreak(WordBreak.BREAK_ALL)
      .copyOption(CopyOptions.LocalDevice).margin({ bottom: 8 })
    Column() {
      SectionHeading({ title: $r('app.string.connection_path_section') })
      DetailField({ label: $r('app.string.conn_route'), value: chainsLabel(this.flow() as FlowInfo, this.status.node),
        stacked: true })
      DetailField({ label: $r('app.string.policy_rule'), value: this.flow()?.rule ?? '—', stacked: true })
      DetailField({ label: $r('app.string.conn_address'), value: this.flow()?.address ?? '—', stacked: true })
      DetailField({ label: $r('app.string.conn_protocol'), value: (this.flow()?.network ?? '').toUpperCase(), divider: false })
    }
    .width('100%')
    Column() {
      SectionHeading({ title: $r('app.string.connection_transfer_section') })
      DetailField({ label: $r('app.string.data_download'), value: formatBytes(this.flow()?.down ?? 0) })
      DetailField({ label: $r('app.string.data_upload'), value: formatBytes(this.flow()?.up ?? 0) })
      DetailField({ label: $r('app.string.conn_start_time'), value: formatClock(this.flow()?.start ?? ''), divider: false })
    }
    .width('100%')

    Button($r('app.string.conn_close'))
      .height(44)
      .fontSize(14)
      .fontColor('#A5223A')
      .backgroundColor(SURFACE_2)
      .borderRadius(14)
      .margin({ top: 12 })
      .onClick(() => {
        this.sheets.openClose(this.flowId, '终止连接');
      })
  }

  build() {
    Column({ space: 16 }) {
      if (this.flow() === undefined) {
        EmptyState({ artwork: $r('app.media.empty_connections'), title: $r('app.string.conn_ended'), compact: true })
      } else {
        this.details()
      }
    }
    .width('100%').alignItems(HorizontalAlign.Start)
  }
}

@Component
export struct ConnectionDetailPage {
  @Consume('appPageContentWidth') private pageContentWidth: number;
  @Prop flowId: string = '';

  build() {
    Scroll(flowScroller) {
      Row() {
        ConnectionDetailContent({ flowId: this.flowId })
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
