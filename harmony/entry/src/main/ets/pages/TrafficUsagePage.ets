import { CapsuleSegmentButtonV2, LengthMetrics, SegmentButtonV2Items } from '@kit.ArkUI';
import { EmptyState, SectionHeading } from '../components/PagePatterns';
import { TrafficRange, UsagePoint, UsageSummary, summarizeUsage } from '../model/TrafficUsage';
import { TrafficSample } from '../model/VpnRuntime';
import { formatBytes, formatClock, formatDay } from '../ui/Format';
import { usageScroller } from '../ui/NavigationScrollers';
import { BACKGROUND, BLUE_LIGHT, BODY_SIZE, INK, LINE, MUTED, PAGE_BOTTOM_INSET, PAGE_PADDING, PAGE_TOP_PADDING,
  PRIMARY, SECTION_TITLE_SIZE, SELECTION_SURFACE, SUPPORT_SIZE, SURFACE, WIDE_CONTENT_MAX_WIDTH } from '../ui/Theme';
import { TrafficBucket, VpnStatus } from '../vpn/VpnFiles';

interface UsageMetric {
  label: Resource;
  value: number;
  tone: ResourceColor;
}

const RANGE_ITEMS: SegmentButtonV2Items = new SegmentButtonV2Items([
  { text: $r('app.string.usage_live') },
  { text: $r('app.string.usage_today') },
  { text: $r('app.string.data_recent_7_days') },
  { text: $r('app.string.network_recent_31_days') }
]);

const VIEW_ITEMS: SegmentButtonV2Items = new SegmentButtonV2Items([
  { text: $r('app.string.usage_chart') },
  { text: $r('app.string.usage_table') }
]);

@Component
export struct UsagePage {
  @Consume('vpnHistory') @Watch('refreshRange') history: TrafficBucket[];
  @Consume('vpnSamples') samples: TrafficSample[];
  @Consume('vpnStatus') status: VpnStatus;
  @State private range: TrafficRange = TrafficRange.Week;
  @State private summary: UsageSummary = { points: [], up: 0, down: 0, hasRecords: false };
  @State private table: boolean = false;
  @State private selectedAt: number = -1;
  @State private viewportWidth: number = 0;

  aboutToAppear(): void {
    this.refreshRange();
  }

  private refreshRange(): void {
    if (this.range === TrafficRange.Live) {
      return;
    }
    this.summary = summarizeUsage(this.history, this.range, Date.now());
  }

  private selectRange(range: TrafficRange): void {
    this.range = range;
    this.selectedAt = -1;
    this.refreshRange();
  }

  private live(): boolean {
    return this.range === TrafficRange.Live;
  }

  private series(): UsagePoint[] {
    if (!this.live()) {
      return this.summary.points;
    }
    return this.status.phase === 'connected' ? this.samples : [];
  }

  private hasData(): boolean {
    return this.live() ? this.series().length > 0 : this.summary.hasRecords;
  }

  private peak(): number {
    return this.series().reduce((peak: number, point: UsagePoint) => Math.max(peak, point.up + point.down), 1);
  }

  private latestFirst(): UsagePoint[] {
    return this.series().slice().reverse();
  }

  private focusedPoint(): UsagePoint | undefined {
    const series = this.series();
    return series.find((point: UsagePoint) => point.at === this.selectedAt) ?? series[series.length - 1];
  }

  private amount(bytes: number): string {
    return formatBytes(bytes) + (this.live() ? '/s' : '');
  }

  private label(point: UsagePoint): string {
    return this.live() || this.range === TrafficRange.Today ? formatClock(point.at.toString()) : formatDay(point.at);
  }

  private wide(): boolean {
    return this.viewportWidth >= 760;
  }

  @Builder
  periodOptions() {
    Row() {
      CapsuleSegmentButtonV2({ items: RANGE_ITEMS, selectedIndex: this.range,
        $selectedIndex: (index: number) => { this.selectRange(index as TrafficRange); },
        itemMinHeight: LengthMetrics.vp(44), itemBorderRadius: LengthMetrics.vp(22),
        buttonBorderRadius: LengthMetrics.vp(26)
      })
    }
    .width('100%')
  }

  @Builder
  metric(metric: UsageMetric) {
    Row({ space: 6 }) {
      Row().width(7).height(7).backgroundColor(metric.tone).borderRadius(4)
      Text(metric.label).fontSize(SUPPORT_SIZE).fontColor(MUTED)
      Text(this.amount(metric.value)).fontSize(SUPPORT_SIZE).fontWeight(FontWeight.Medium).fontColor(INK)
    }
    .margin({ right: 12, bottom: 4 })
  }

  @Builder
  chart() {
    Column({ space: 7 }) {
      Text(this.amount(this.peak())).fontSize(11).fontColor(MUTED).width('100%')
      Stack({ alignContent: Alignment.Bottom }) {
        Column() {
          Divider().color(LINE)
          Divider().color(LINE)
          Divider().color(LINE)
          Divider().color(LINE)
        }
        .width('100%').height(150).justifyContent(FlexAlign.SpaceBetween)
        Row({ space: 3 }) {
          ForEach(this.series(), (point: UsagePoint) => {
            Button({ type: ButtonType.Normal }) {
              Column({ space: 1 }) {
                if (point.up > 0) {
                  Rect().width('100%').height(point.up / this.peak() * 144).fill(BLUE_LIGHT).radius(2)
                }
                if (point.down > 0) {
                  Rect().width('100%').height(point.down / this.peak() * 144).fill(PRIMARY).radius(2)
                }
              }
              .width('100%').height('100%').justifyContent(FlexAlign.End)
            }
            .layoutWeight(1).height(150).padding(0).borderRadius(3)
            .backgroundColor(this.focusedPoint()?.at === point.at ? SELECTION_SURFACE : Color.Transparent)
            .accessibilityText(this.label(point) + ' · ' + this.amount(point.down + point.up))
            .accessibilitySelected(this.focusedPoint()?.at === point.at)
            .onClick(() => { this.selectedAt = point.at; })
          }, (point: UsagePoint) => `${this.range}/${point.at}/${point.up}/${point.down}`)
        }
        .width('100%').height(150)
      }
      .width('100%').height(150)
      Row() {
        Text(this.label(this.series()[0])).fontSize(11).fontColor(MUTED)
        Blank()
        Text(this.label(this.series()[this.series().length - 1])).fontSize(11).fontColor(MUTED)
      }
      .width('100%')
    }
    .width('100%').margin({ top: 8 })
  }

  @Builder
  tableRow(time: ResourceStr, download: ResourceStr, upload: ResourceStr, header: boolean = false) {
    Row({ space: 5 }) {
      Text(time).fontSize(SUPPORT_SIZE).fontColor(header ? MUTED : INK).layoutWeight(1)
      Text(download).fontSize(SUPPORT_SIZE).fontColor(header ? MUTED : INK)
        .textAlign(TextAlign.End).layoutWeight(1)
      Text(upload).fontSize(SUPPORT_SIZE).fontColor(header ? MUTED : INK)
        .textAlign(TextAlign.End).layoutWeight(1)
    }
    .width('100%').constraintSize({ minHeight: 40 }).padding({ top: 6, bottom: 6 })
    .border({ width: { bottom: 1 }, color: LINE })
  }

  @Builder
  usagePanel() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text(this.live() ? $r('app.string.usage_live_rate') : $r('app.string.usage_total'))
          .fontSize(SECTION_TITLE_SIZE).fontWeight(FontWeight.Medium).fontColor(INK).layoutWeight(1)
        Row() {
          CapsuleSegmentButtonV2({ items: VIEW_ITEMS, selectedIndex: this.table ? 1 : 0,
            $selectedIndex: (index: number) => { this.table = index === 1; },
            itemMinHeight: LengthMetrics.vp(44), itemBorderRadius: LengthMetrics.vp(22),
            buttonBorderRadius: LengthMetrics.vp(26)
          })
        }
        .width(this.viewportWidth < 360 ? 106 : 132)
      }
      .width('100%')
      Text(this.amount(this.live() ? this.status.up + this.status.down : this.summary.up + this.summary.down))
        .fontSize(34).fontWeight(FontWeight.Medium).fontColor(INK).width('100%')
      Flex({ wrap: FlexWrap.Wrap }) {
        this.metric({ label: $r('app.string.data_download'),
          value: this.live() ? this.status.down : this.summary.down, tone: PRIMARY })
        this.metric({ label: $r('app.string.data_upload'),
          value: this.live() ? this.status.up : this.summary.up, tone: BLUE_LIGHT })
      }
      .width('100%')
      if (this.table) {
        this.tableRow($r('app.string.usage_period'), $r('app.string.data_download'), $r('app.string.data_upload'), true)
        ForEach(this.latestFirst(), (point: UsagePoint) => {
          this.tableRow(this.label(point), this.amount(point.down), this.amount(point.up))
        }, (point: UsagePoint) => `${this.range}/${point.at}/${point.up}/${point.down}`)
      } else {
        this.chart()
      }
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(16).borderRadius(16).backgroundColor(SURFACE)
    .border({ width: 1, color: LINE })
  }

  @Builder
  periodDetail() {
    Column({ space: 9 }) {
      SectionHeading({ title: this.live() ? $r('app.string.data_session') : $r('app.string.usage_period') })
      if (this.live()) {
        Text(formatBytes(this.status.total)).fontSize(24).fontWeight(FontWeight.Medium).fontColor(INK).width('100%')
        Text($r('app.string.usage_live_note')).fontSize(SUPPORT_SIZE).fontColor(MUTED).width('100%')
      } else if (this.focusedPoint() !== undefined) {
        Text(this.label(this.focusedPoint() as UsagePoint)).fontSize(BODY_SIZE).fontColor(INK).width('100%')
        this.metric({ label: $r('app.string.data_download'), value: this.focusedPoint()?.down ?? 0, tone: PRIMARY })
        this.metric({ label: $r('app.string.data_upload'), value: this.focusedPoint()?.up ?? 0, tone: BLUE_LIGHT })
      }
    }
    .width('100%').alignItems(HorizontalAlign.Start)
    .padding(16).borderRadius(16).backgroundColor(SURFACE).border({ width: 1, color: LINE })
  }

  build() {
    Scroll(usageScroller) {
      Column({ space: 14 }) {
        Text($r('app.string.usage_scope')).fontSize(SUPPORT_SIZE).fontColor(MUTED).width('100%')
        this.periodOptions()
        if (!this.hasData()) {
          EmptyState({
            artwork: $r('app.media.empty_usage'),
            title: $r('app.string.usage_empty_title'),
            detail: $r('app.string.usage_empty_detail')
          })
        } else if (this.wide()) {
          Row({ space: 18 }) {
            Column() { this.usagePanel() }
              .layoutWeight(2)
            Column() { this.periodDetail() }
              .layoutWeight(1)
          }
          .width('100%').alignItems(VerticalAlign.Top)
        } else {
          this.usagePanel()
          this.periodDetail()
        }
      }
      .width('100%').constraintSize({ maxWidth: WIDE_CONTENT_MAX_WIDTH })
      .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: PAGE_TOP_PADDING, bottom: PAGE_BOTTOM_INSET })
    }
    .width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Auto).backgroundColor(BACKGROUND)
    .onSizeChange((_old: SizeOptions, size: SizeOptions) => { this.viewportWidth = Number(size.width); })
  }
}
