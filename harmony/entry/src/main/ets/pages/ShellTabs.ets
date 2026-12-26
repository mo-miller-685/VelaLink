import { SymbolGlyphModifier } from '@kit.ArkUI';
import { HdsTabs, hdsMaterial } from '@kit.UIDesignKit';
import { HomePage } from './HomePage';
import { RoutesPage } from './RoutesPage';
import { ConnectionsPage } from './ConnectionsPage';
import { SettingsPage } from './SettingsPage';
import { BOTTOM_CONTENT_INSET, LINE, PAGE_BOTTOM_INSET, PRIMARY, SECONDARY, SIDE_NAV_MIN_WIDTH, SIDE_NAV_WIDTH,
  SURFACE, SURFACE_2, TAB_BOTTOM_MARGIN, TAB_HEIGHT, TWO_COLUMN_MIN_WIDTH } from '../ui/Theme';

interface ShellTab {
  label: Resource;
  icon: Resource;
}

const TABS: ShellTab[] = [
  { label: $r('app.string.tab_home'), icon: $r('sys.symbol.house') },
  { label: $r('app.string.tab_routes'), icon: $r('sys.symbol.compass') },
  { label: $r('app.string.tab_connections'), icon: $r('sys.symbol.link') },
  { label: $r('app.string.tab_settings'), icon: $r('sys.symbol.gearshape') }
];

function overviewListWidth(windowWidth: number): number {
  return Math.min((windowWidth - SIDE_NAV_WIDTH) * 0.42, 464);
}

@Component
export struct ShellTabs {
  @Link selectedTab: number;
  @Prop windowWidth: number = 0;
  @Prop shortWindow: boolean = false;
  @Prop visible: boolean = true;
  settingsStack?: NavPathStack;
  settingsChildStack?: NavPathStack;
  @BuilderParam settingsDetail: () => void;
  @BuilderParam settingsChildDetail: () => void;
  @BuilderParam splitRoutes: () => void;
  @BuilderParam connectionDetail: () => void;
  onOpenConnectionDetail: (name: string) => void = (_name: string): void => {};
  onExit: () => void = (): void => {};

  private sideNavigation(): boolean {
    return this.windowWidth >= SIDE_NAV_MIN_WIDTH;
  }

  private twoColumns(): boolean {
    return this.windowWidth >= SIDE_NAV_WIDTH + TWO_COLUMN_MIN_WIDTH;
  }

  private bottomInset(): number {
    return this.sideNavigation() ? PAGE_BOTTOM_INSET : BOTTOM_CONTENT_INSET;
  }

  private tabStyle(index: number): BottomTabBarStyle {
    const item = TABS[index];
    return new BottomTabBarStyle({
      normal: new SymbolGlyphModifier(item.icon).fontSize(21).fontColor([SECONDARY]),
      selected: new SymbolGlyphModifier(item.icon).fontSize(21).fontColor([PRIMARY])
    }, item.label).labelStyle({
      font: { size: 10 },
      selectedColor: PRIMARY,
      unselectedColor: SECONDARY
    });
  }

  @Builder
  home() {
    HomePage({ active: this.visible && this.selectedTab === 0, bottomInset: this.bottomInset(),
      twoColumns: this.twoColumns(), shortWindow: this.shortWindow })
  }

  @Builder
  routes() {
    if (this.twoColumns()) {
      this.splitRoutes()
    } else {
      RoutesPage({ bottomInset: this.bottomInset() })
    }
  }

  @Builder
  connections() {
    if (this.twoColumns()) {
      Row() {
        Column() {
          ConnectionsPage({ bottomInset: this.bottomInset(), onOpenDetail: this.onOpenConnectionDetail })
        }
        .width(overviewListWidth(this.windowWidth)).height('100%')
        .border({ width: { right: 1 }, color: LINE })

        Column() { this.connectionDetail() }
        .layoutWeight(1).height('100%')
      }
      .width('100%').height('100%')
    } else {
      ConnectionsPage({ bottomInset: this.bottomInset() })
    }
  }

  @Builder
  settings() {
    SettingsPage({ bottomInset: this.bottomInset(), onExit: this.onExit,
      splitView: this.twoColumns(), detailStack: this.settingsStack, childStack: this.settingsChildStack,
      detailPane: () => { this.settingsDetail() }, childPane: () => { this.settingsChildDetail() } })
  }

  @Builder
  wideTabs() {
    Row() {
      Scroll() {
        Column({ space: 8 }) {
          ForEach(TABS, (tab: ShellTab, index: number) => {
            Button({ type: ButtonType.Normal, stateEffect: false }) {
              Column({ space: 4 }) {
                SymbolGlyph(tab.icon).fontSize(21).fontColor([this.selectedTab === index ? PRIMARY : SECONDARY])
                Text(tab.label).fontSize(12).fontColor(this.selectedTab === index ? PRIMARY : SECONDARY)
              }
            }
            .id('side-tab-' + index)
            .width('100%').height(60).padding(0).borderRadius(16)
            .backgroundColor(this.selectedTab === index ? SURFACE_2 : Color.Transparent)
            .hoverEffect(HoverEffect.None)
            .accessibilityText(tab.label)
            .accessibilitySelected(this.selectedTab === index)
            .onClick(() => { this.selectedTab = index; })
          }, (_tab: ShellTab, index: number) => index.toString())
        }
        .width('100%').padding({ left: 10, right: 10, top: 12, bottom: 12 })
      }
      .width(SIDE_NAV_WIDTH).height('100%').align(Alignment.Top).scrollBar(BarState.Off)
      .backgroundColor(SURFACE)
      .border({ width: { right: 1 }, color: LINE })

      Stack() {
        Column() { this.home() }
        .width('100%').height('100%').visibility(this.selectedTab === 0 ? Visibility.Visible : Visibility.None)
        Column() { this.routes() }
        .width('100%').height('100%').visibility(this.selectedTab === 1 ? Visibility.Visible : Visibility.None)
        Column() { this.connections() }
        .width('100%').height('100%').visibility(this.selectedTab === 2 ? Visibility.Visible : Visibility.None)
        Column() { this.settings() }
        .width('100%').height('100%').visibility(this.selectedTab === 3 ? Visibility.Visible : Visibility.None)
      }
      .layoutWeight(1).height('100%')
    }
    .width('100%').height('100%')
  }

  @Builder
  bottomTabs() {
    HdsTabs({ index: this.selectedTab }) {
      TabContent() {
        this.home()
      }
      .tabBar(this.tabStyle(0))

      TabContent() {
        this.routes()
      }
      .tabBar(this.tabStyle(1))

      TabContent() {
        this.connections()
      }
      .tabBar(this.tabStyle(2))

      TabContent() {
        this.settings()
      }
      .tabBar(this.tabStyle(3))
    }
    .barPosition(BarPosition.End)
    .vertical(false)
    .scrollable(false)
    .barOverlap(true)
    .barHeight(TAB_HEIGHT)
    .barFloatingStyle({
      barBottomMargin: TAB_BOTTOM_MARGIN,
      systemMaterialEffect: {
        materialType: hdsMaterial.MaterialType.ADAPTIVE,
        materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE
      }
    })
    .barBackgroundColor(Color.Transparent)
    .animationDuration(0)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    .width('100%')
    .height('100%')
    .onChange((index: number) => {
      this.selectedTab = index;
    })
  }

  build() {
    if (this.sideNavigation()) {
      this.wideTabs()
    } else {
      this.bottomTabs()
    }
  }
}
