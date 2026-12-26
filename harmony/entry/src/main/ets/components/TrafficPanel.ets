import { TrafficSample } from '../model/VpnRuntime';
import { formatBytes } from '../ui/Format';
import { BLUE_LIGHT, INK, LINE, MUTED, PRIMARY } from '../ui/Theme';

interface TrafficMetric {
  label: Resource;
  value: string;
}

@Component
export struct TrafficBars {
  @Prop @Watch('updateScale') samples: TrafficSample[] = [];
  @State private peakTraffic: number = 1;

  aboutToAppear(): void {
    this.updateScale();
  }

  private updateScale(): void {
    let max = 1;
    for (let i = 0; i < this.samples.length; i++) {
      const item = this.samples[i];
      max = Math.max(max, item.up + item.down);
    }
    this.peakTraffic = max;
  }

  build() {
    Row({ space: 2 }) {
      ForEach(this.samples, (item: TrafficSample) => {
        Column({ space: 2 }) {
          Column()
            .width('100%')
            .height(Math.max(1, (item.up / this.peakTraffic) * 48))
            .backgroundColor(BLUE_LIGHT)
            .borderRadius({ topLeft: 2, topRight: 2 })
          Column()
            .width('100%')
            .height(Math.max(1, (item.down / this.peakTraffic) * 48))
            .backgroundColor(PRIMARY)
            .borderRadius({ topLeft: 3, topRight: 3, bottomLeft: 1, bottomRight: 1 })
        }
        .layoutWeight(1)
        .height(132)
        .justifyContent(FlexAlign.End)
      }, (item: TrafficSample) => item.at.toString())
    }
    .width('100%')
    .height(132)
    .clip(true)
    .alignItems(VerticalAlign.Bottom)
    .border({ width: { bottom: 1 }, color: LINE })
  }
}

@Component
export struct TrafficPanel {
  @Prop samples: TrafficSample[] = [];
  @Prop total: number = 0;
  @Prop title: ResourceStr = $r('app.string.data_traffic');
  @Prop subtitle: ResourceStr = $r('app.string.data_session');
  @Prop keepChartVisible: boolean = false;
  @Prop detailed: boolean = false;
  @Prop activeConnections: number = 0;
  onTitleClick?: () => void;

  private peakRate(): number {
    return this.samples.reduce((peak: number, sample: TrafficSample) => Math.max(peak, sample.down + sample.up), 0);
  }

  @Builder
  metric(item: TrafficMetric) {
    Column({ space: 4 }) {
      Text(item.label).fontSize(12).fontColor(MUTED)
      Text(item.value).fontSize(16).fontWeight(FontWeight.Medium).fontColor(INK)
    }
    .alignItems(HorizontalAlign.Start).padding({ right: 16, bottom: 6 })
  }

  build() {
    Column({ space: 6 }) {
      Row() {
        if (this.onTitleClick !== undefined) {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 6 }) {
              Text(this.title).fontSize(16).fontWeight(FontWeight.Bold).fontColor(INK)
              SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([MUTED])
            }
          }
          .constraintSize({ minHeight: 44 }).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText($r('app.string.title_usage')).onClick(() => { this.onTitleClick?.(); })
        } else {
          Text(this.title).fontSize(16).fontWeight(FontWeight.Bold).fontColor(INK)
        }
        Blank()
        Text(this.subtitle).fontSize(12).fontColor(MUTED)
      }
      .width('100%')

      Text(formatBytes(this.total))
        .fontSize(36)
        .fontWeight(FontWeight.Medium)
        .fontColor(INK)
        .letterSpacing(-1.7)
        .margin({ top: 12 })
        .alignSelf(this.keepChartVisible ? ItemAlign.Start : ItemAlign.Auto)

      if (this.detailed) {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
          this.metric({ label: $r('app.string.data_recent_peak'), value: formatBytes(this.peakRate()) + '/s' })
          this.metric({ label: $r('app.string.title_active_connections'), value: this.activeConnections.toString() })
        }
        .width('100%').margin({ top: 8, bottom: 4 })
      }

      Text(this.samples.length > 0 ? $r('app.string.data_recent_24_seconds') : $r('app.string.data_traffic_empty'))
        .fontSize(12)
        .fontColor(MUTED)
        .width('100%')

      if (this.samples.length > 0 || this.keepChartVisible) {
        Stack({ alignContent: Alignment.Bottom }) {
          if (this.keepChartVisible) {
            Column() {
              Divider().color(LINE)
              Divider().color(LINE)
              Divider().color(LINE)
              Divider().color(LINE)
            }
            .width('100%').height(132).justifyContent(FlexAlign.SpaceBetween)
          }
          if (this.samples.length > 0) {
            TrafficBars({ samples: this.samples })
          }
        }
        .width('100%')
        .margin({ top: 18 })
        Row({ space: 18 }) {
          Row({ space: 5 }) {
            Column().width(8).height(8).borderRadius(2).backgroundColor(PRIMARY)
            Text($r('app.string.data_download')).fontSize(12).fontColor(MUTED)
          }
          Row({ space: 5 }) {
            Column().width(8).height(8).borderRadius(2).backgroundColor(BLUE_LIGHT)
            Text($r('app.string.data_upload')).fontSize(12).fontColor(MUTED)
          }
        }
        .width('100%')
        .margin({ top: 10 })
      }
    }
    .width('100%')
  }
}
