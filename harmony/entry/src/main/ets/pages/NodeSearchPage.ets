import { ProfileInfo, ModeLibrary, VpnStatus } from '../vpn/VpnFiles';
import { NODE_AUTO, NODE_FALLBACK, NODE_MANUAL } from '../model/NodeSelection';
import { SheetController } from '../model/SheetModels';
import { VpnRuntime } from '../model/VpnRuntime';
import { NODE_MODE_SELECT, NODE_MODE_SPEED } from '../model/RouteParams';
import { nodesScroller } from '../ui/NavigationScrollers';
import {
  BACKGROUND,
  INK,
  MUTED,
  PAGE_BOTTOM_INSET,
  PAGE_PADDING,
  PAGE_TOP_PADDING,
  PRIMARY
} from '../ui/Theme';
import { ProfileNodes } from '../components/ProfileNodes';

function emptyProfile(): ProfileInfo {
  return { id: '', title: '', nodes: [], selected: 0 };
}

@Component
export struct NodeSearchPage {
  @Consume('appPageContentWidth') private pageContentWidth: number;
  @Prop nodeProfileId: string = '';
  @Prop mode: string = '';
  @Consume('vpnProfiles') profiles: ProfileInfo[];
  @Consume('vpnActiveProfile') activeProfile: ProfileInfo | undefined;
  @Consume('vpnSettings') settings: ModeLibrary;
  @Consume('vpnStatus') status: VpnStatus;
  @Consume('vpnRuntime') runtime: VpnRuntime;
  @Consume('sheetController') sheets: SheetController;
  @State autoProbe: boolean = false;

  aboutToAppear(): void {
    this.autoProbe = this.settings.autoProbe;
  }

  private profile(): ProfileInfo | undefined {
    const found = this.profiles.find((item: ProfileInfo) => item.id === this.nodeProfileId);
    if (found !== undefined) {
      return found;
    }
    const active = this.activeProfile;
    if (active !== undefined) {
      return active;
    }
    return this.profiles.length > 0 ? this.profiles[0] : undefined;
  }

  private profileSafe(): ProfileInfo {
    const profile = this.profile();
    return profile !== undefined ? profile : emptyProfile();
  }

  private toggleAutoProbe(isOn: boolean): void {
    this.autoProbe = isOn;
    this.runtime.action('autoProbe', isOn ? 'true' : 'false').then((error: string) => {
      if (error.length > 0) {
        this.sheets.openMessage('操作提示', error);
      }
    });
  }

  private strategy(): number {
    return this.settings.nodeStrategy ?? NODE_MANUAL;
  }

  private strategyDescription(): string {
    switch (this.strategy()) {
      case NODE_AUTO:
        return '优先选择延迟最低的可用节点。';
      case NODE_FALLBACK:
        return '优先连接首选节点。当前节点失效时，按列表顺序切换到可用节点。';
      default:
        return '使用你选中的节点。';
    }
  }

  build() {
    Scroll(nodesScroller) {
      Row() {
        Column({ space: 10 }) {
          if (this.profile() === undefined) {
            Text($r('app.string.nodes_missing_config')).fontSize(14).fontColor(MUTED).width('100%')
          } else {
            if (this.mode === NODE_MODE_SELECT) {
              Text(this.strategyDescription())
                .fontSize(12)
                .fontColor(MUTED)
                .width('100%')
              if (this.status.phase === 'connected') {
                Text('正在使用 ' + this.status.node)
                  .fontSize(13)
                  .fontColor(PRIMARY)
                  .width('100%')
              }
            } else if (this.mode === NODE_MODE_SPEED) {
              Row() {
                Column({ space: 3 }) {
                  Text($r('app.string.nodes_auto_test')).fontSize(14).fontColor(INK)
                  Text('未连接时，缩短当前配置的前台测速间隔。')
                    .fontSize(12)
                    .fontColor(MUTED)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.autoProbe })
                  .selectedColor(PRIMARY)
                  .onChange((isOn: boolean) => {
                    this.toggleAutoProbe(isOn);
                  })
              }
              .width('100%')
              .padding({ bottom: 10 })
            }

            ProfileNodes({
              profile: this.profileSafe(),
              selectedText: this.mode === NODE_MODE_SELECT && this.strategy() !== NODE_MANUAL ? '首选节点' : '当前节点'
            })
          }
        }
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
