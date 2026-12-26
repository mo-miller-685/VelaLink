import { VpnStatus } from '../vpn/VpnFiles';
import { TrafficSample } from '../model/VpnRuntime';
import {
  ROUTE_APPS,
  ROUTE_CONNECTIONS,
  ROUTE_DIAGNOSTICS,
  ROUTE_USAGE
} from '../model/RouteParams';
import { connectionsScroller } from '../ui/NavigationScrollers';
import {
  BACKGROUND,
  BOTTOM_CONTENT_INSET,
  MUTED,
  PAGE_MAX_WIDTH,
  PAGE_PADDING,
  PAGE_TOP_PADDING
} from '../ui/Theme';
import { TrafficPanel } from '../components/TrafficPanel';
import { SettingRow } from '../components/SettingRow';
import { SectionHeading } from '../components/PagePatterns';

@Component
export struct ConnectionsPage {
  @Prop bottomInset: number = BOTTOM_CONTENT_INSET;
  onOpenDetail?: (name: string) => void;
  @Consume('vpnStatus') status: VpnStatus;
  @Consume('vpnSamples') samples: TrafficSample[];
  @Consume('appStack') stack: NavPathStack;

  private open(name: string): void {
    if (this.onOpenDetail !== undefined) {
      this.onOpenDetail(name);
    } else {
      this.stack.pushPath(new NavPathInfo(name, null), true);
    }
  }

  @Builder
  connectionActions() {
    SectionHeading({ title: $r('app.string.conn_usage_group') })
    SettingRow({
      label: $r('app.string.title_active_connections'),
      symbol: $r('sys.symbol.link'),
      detail: (this.status.count ?? 0).toString(),
      onRowClick: (): void => {
        this.open(ROUTE_CONNECTIONS);
      }
    })
    SettingRow({
      label: $r('app.string.title_usage'),
      symbol: $r('sys.symbol.performance'),
      onRowClick: (): void => {
        this.open(ROUTE_USAGE);
      }
    })

    Column() {
      SectionHeading({ title: $r('app.string.conn_network_group') })
    }
    .width('100%').margin({ top: 16 })
    SettingRow({
      label: $r('app.string.title_apps'),
      symbol: $r('sys.symbol.square_grid_2x2'),
      detail: '',
      onRowClick: (): void => {
        this.open(ROUTE_APPS);
      }
    })
    SettingRow({
      label: $r('app.string.title_diagnostics'),
      symbol: $r('sys.symbol.performance'),
      detail: '',
      onRowClick: (): void => {
        this.open(ROUTE_DIAGNOSTICS);
      }
    })
  }

  build() {
    Scroll(connectionsScroller) {
      Row() {
        Column({ space: 6 }) {
          this.connectionActions()
          if (this.onOpenDetail === undefined) {
            TrafficPanel({ samples: this.samples, total: this.status.total })
              .margin({ top: 18 })
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: PAGE_MAX_WIDTH })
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
    .scrollBar(this.onOpenDetail !== undefined ? BarState.Auto : BarState.Off)
  }
}
