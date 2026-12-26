import { ProfileInfo } from '../vpn/VpnFiles';
import { ProfileActionCommand, SheetController } from '../model/SheetModels';
import { VpnRuntime } from '../model/VpnRuntime';
import { ProfileRoute, ROUTE_IMPORT, ROUTE_ORDER, ROUTE_PROFILE } from '../model/RouteParams';
import { manageScroller, orderScroller } from '../ui/NavigationScrollers';
import {
  BACKGROUND,
  DANGER,
  INK,
  LINE,
  MUTED,
  PAGE_BOTTOM_INSET,
  PAGE_PADDING,
  PAGE_TOP_PADDING,
  PRIMARY,
  SURFACE_2
} from '../ui/Theme';
import { profileSeed } from '../ui/Format';
import { ProfileCard } from '../components/ProfileCard';
import { EmptyState } from '../components/PagePatterns';
import { SettingRow } from '../components/SettingRow';
import { ProfileNodes } from '../components/ProfileNodes';
import { emptySharedProfile, SharedProfile } from '../services/PlatformServices';

function emptyProfile(): ProfileInfo {
  return { id: '', title: '', nodes: [], selected: 0 };
}

@Component
export struct ManageProfilesPage {
  @Consume('appPageContentWidth') private pageContentWidth: number;
  @Consume('vpnProfiles') profiles: ProfileInfo[];
  @Consume('vpnActiveProfile') activeProfile: ProfileInfo | undefined;
  @Consume('sheetController') sheets: SheetController;
  @Consume('appStack') stack: NavPathStack;
  @Consume('importValue') importValue: string;
  @Consume('importError') importError: string;
  @Consume('importSharedFile') importSharedFile: SharedProfile;

  private isActive(profile: ProfileInfo): boolean {
    return this.activeProfile !== undefined && this.activeProfile.id === profile.id;
  }

  private openProfile(profile: ProfileInfo): void {
    const index = this.profiles.findIndex((item: ProfileInfo) => item.id === profile.id);
    const route: ProfileRoute = { id: profile.id, index: Math.max(0, index) };
    this.stack.pushPath(new NavPathInfo(ROUTE_PROFILE, route), true);
  }

  private openOrder(): void {
    this.stack.pushPath(new NavPathInfo(ROUTE_ORDER, null), true);
  }

  private openImport(): void {
    this.importValue = '';
    this.importError = '';
    this.importSharedFile = emptySharedProfile();
    this.stack.pushPath(new NavPathInfo(ROUTE_IMPORT, null), true);
  }

  build() {
    Scroll(manageScroller) {
      Row() {
        Column({ space: 12 }) {
          if (this.profiles.length === 0) {
            EmptyState({ artwork: $r('app.media.empty_profiles'), title: $r('app.string.config_no_profiles'),
              detail: $r('app.string.config_import_hint'), action: $r('app.string.title_import'),
              onAction: () => { this.openImport(); } })
          } else {
            GridRow({ columns: 2, gutter: { x: 16, y: 12 },
              breakpoints: { reference: BreakpointsReference.ComponentSize, value: ['600vp'] } }) {
              ForEach(this.profiles, (profile: ProfileInfo) => {
                GridCol({ span: this.profiles.length === 1 ? 2 : { xs: 2, sm: 1 } }) {
                  Column() {
                    ProfileCard({
                      profile: profile,
                      seed: profileSeed(profile, this.profiles),
                      front: this.isActive(profile),
                      onOpen: (item: ProfileInfo): void => this.openProfile(item)
                    })
                    Button($r('app.string.action_remove'))
                      .height(44)
                      .fontSize(13)
                      .fontColor(DANGER)
                      .backgroundColor(Color.Transparent)
                      .onClick(() => { this.sheets.openRemove(profile); })
                  }
                  .width('100%').alignItems(HorizontalAlign.End)
                }
              }, (profile: ProfileInfo) => profile.id)
            }
            .width('100%')
          }

          if (this.profiles.length > 1) {
            SettingRow({
              label: $r('app.string.title_order'),
              detail: '',
              onRowClick: (): void => {
                this.openOrder();
              }
            })
          }

          if (this.profiles.length > 0) {
            Button($r('app.string.title_import'))
              .width('100%').height(44).fontSize(14).fontColor(PRIMARY)
              .backgroundColor(SURFACE_2).borderRadius(14).onClick(() => { this.openImport(); })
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

@Component
export struct ProfileOrderPage {
  @Consume('appPageContentWidth') private pageContentWidth: number;
  @Consume('vpnProfiles') profiles: ProfileInfo[];
  @Consume('vpnRuntime') runtime: VpnRuntime;
  @Consume('vpnBusy') busy: string;
  @Consume('sheetController') sheets: SheetController;

  private move(profile: ProfileInfo, delta: number): void {
    if (this.busy.length > 0) {
      return;
    }
    const command: ProfileActionCommand = { id: profile.id, index: delta, text: '' };
    this.runtime.action('move', JSON.stringify(command)).then((error: string) => {
      if (error.length > 0) {
        this.sheets.openMessage('操作提示', error);
      }
    });
  }

  build() {
    Scroll(orderScroller) {
      Row() {
        Column() {
          ForEach(this.profiles, (profile: ProfileInfo, index: number) => {
            Row({ space: 12 }) {
              Column({ space: 4 }) {
                Text(profile.title)
                  .fontSize(15)
                  .fontColor(INK)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(index === 0 ? '当前首选' : '备用配置').fontSize(12).fontColor(MUTED)
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Button($r('app.string.action_move_up'))
                .height(36)
                .fontSize(12)
                .fontColor(PRIMARY)
                .backgroundColor(SURFACE_2)
                .borderRadius(18)
                .enabled(index > 0 && this.busy.length === 0)
                .onClick(() => {
                  this.move(profile, -1);
                })
              Button($r('app.string.action_move_down'))
                .height(36)
                .fontSize(12)
                .fontColor(PRIMARY)
                .backgroundColor(SURFACE_2)
                .borderRadius(18)
                .enabled(index < this.profiles.length - 1 && this.busy.length === 0)
                .onClick(() => {
                  this.move(profile, 1);
                })
            }
            .width('100%')
            .height(64)
            .border({ width: { bottom: 1 }, color: LINE })
          }, (profile: ProfileInfo) => profile.id)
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

@Component
export struct ProfileDetailPage {
  @Consume('appPageContentWidth') private pageContentWidth: number;
  @Prop @Watch('updateRoute') profileId: string = '';
  @Prop @Watch('updateRoute') profileIndex: number = 0;
  @Consume('vpnProfiles') @Watch('onProfiles') profiles: ProfileInfo[];
  @Consume('appStack') stack: NavPathStack;
  @State activeId: string = '';
  @State activeIndex: number = 0;

  aboutToAppear(): void {
    this.updateRoute();
  }

  private updateRoute(): void {
    this.activeId = this.profileId;
    this.activeIndex = this.profileIndex;
  }

  onProfiles(): void {
    if (this.profiles.some((profile: ProfileInfo) => profile.id === this.activeId)) {
      return;
    }
    const next = this.profiles.length > this.activeIndex ? this.profiles[this.activeIndex] : undefined;
    if (next !== undefined) {
      this.activeId = next.id;
      return;
    }
    this.stack.pop(undefined, true);
  }

  private profile(): ProfileInfo | undefined {
    const found = this.profiles.find((item: ProfileInfo) => item.id === this.activeId);
    if (found !== undefined) {
      return found;
    }
    return this.profiles.length > this.activeIndex ? this.profiles[this.activeIndex] : undefined;
  }

  private profileSafe(): ProfileInfo {
    const profile = this.profile();
    return profile !== undefined ? profile : emptyProfile();
  }

  private seedOf(profile: ProfileInfo): number {
    return profileSeed(profile, this.profiles);
  }

  @Builder
  detailCard() {
    ProfileCard({
      profile: this.profileSafe(),
      seed: this.seedOf(this.profileSafe()),
      front: true,
      preview: true
    })
  }

  build() {
    if (this.profile() === undefined) {
      Text($r('app.string.config_missing')).fontSize(14).fontColor(MUTED).width('100%')
        .constraintSize({ maxWidth: this.pageContentWidth })
        .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: PAGE_TOP_PADDING })
    } else {
      ProfileNodes({
        profile: this.profileSafe(),
        showGroups: true,
        stickySearch: true,
        showDetailHeader: true
      }) {
        this.detailCard()
      }
    }
  }
}
