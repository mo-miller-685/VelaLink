import { ProfileInfo } from '../vpn/VpnFiles';
import { ProfileRoute, ROUTE_IMPORT, ROUTE_PROFILE } from '../model/RouteParams';
import { routesScroller } from '../ui/NavigationScrollers';
import {
  BACKGROUND,
  BOTTOM_CONTENT_INSET,
  MUTED,
  PAGE_MAX_WIDTH,
  PAGE_PADDING,
  PAGE_TOP_PADDING,
  PRIMARY,
  SURFACE_2
} from '../ui/Theme';
import { profileSeed } from '../ui/Format';
import { ProfileCard, WALLET_CARD_HEIGHT, WALLET_CARD_STEP } from '../components/ProfileCard';
import { EmptyState } from '../components/PagePatterns';
import { emptySharedProfile, SharedProfile } from '../services/PlatformServices';

@Component
export struct RoutesPage {
  @Prop bottomInset: number = BOTTOM_CONTENT_INSET;
  @Prop focusedProfileId: string = '';
  onOpenDetail?: (route: ProfileRoute) => void;
  @Consume('vpnProfiles') profiles: ProfileInfo[];
  @Consume('vpnActiveProfile') activeProfile: ProfileInfo | undefined;
  @Consume('appStack') stack: NavPathStack;
  @Consume('importValue') importValue: string;
  @Consume('importError') importError: string;
  @Consume('importSharedFile') importSharedFile: SharedProfile;

  private currentProfile(): ProfileInfo | undefined {
    const active = this.activeProfile;
    if (active !== undefined) {
      return active;
    }
    return this.profiles.length > 0 ? this.profiles[0] : undefined;
  }

  private currentCard(): ProfileInfo {
    const active = this.activeProfile;
    if (active !== undefined) {
      return active;
    }
    return this.profiles[0];
  }

  private currentId(): string {
    const profile = this.currentProfile();
    return profile !== undefined ? profile.id : '';
  }

  private reserveProfiles(): ProfileInfo[] {
    const id = this.currentId();
    return this.profiles.filter((profile: ProfileInfo) => profile.id !== id);
  }

  private seedOf(profile: ProfileInfo): number {
    return profileSeed(profile, this.profiles);
  }

  private openImport(): void {
    this.importValue = '';
    this.importError = '';
    this.importSharedFile = emptySharedProfile();
    this.stack.pushPath(new NavPathInfo(ROUTE_IMPORT, null), true);
  }

  private openProfile(profile: ProfileInfo): void {
    const index = this.profiles.findIndex((item: ProfileInfo) => item.id === profile.id);
    const route: ProfileRoute = { id: profile.id, index: Math.max(0, index) };
    if (this.onOpenDetail !== undefined) {
      this.onOpenDetail(route);
    } else {
      this.stack.pushPath(new NavPathInfo(ROUTE_PROFILE, route), true);
    }
  }

  @Builder
  emptyProfiles() {
    EmptyState({ artwork: $r('app.media.empty_profiles'), title: $r('app.string.config_no_profiles'),
      detail: $r('app.string.config_import_hint'), action: $r('app.string.title_import'),
      onAction: () => { this.openImport(); } })
  }

  @Builder
  reserveWallet() {
    Stack({ alignContent: Alignment.TopStart }) {
      ForEach(this.reserveProfiles(), (profile: ProfileInfo, index: number) => {
        ProfileCard({ profile: profile, seed: this.seedOf(profile), peek: true,
          highlighted: profile.id === this.focusedProfileId,
          onOpen: (item: ProfileInfo): void => { this.openProfile(item); } })
          .position({ x: 0, y: index * WALLET_CARD_STEP })
      }, (profile: ProfileInfo) => profile.id)
    }
    .width('100%').height((this.profiles.length - 2) * WALLET_CARD_STEP + WALLET_CARD_HEIGHT)
  }

  @Builder
  currentProfileCard() {
    ProfileCard({
      profile: this.currentCard(),
      seed: this.seedOf(this.currentCard()),
      front: this.currentCard().id === this.activeProfile?.id,
      preview: false,
      highlighted: this.currentCard().id === this.focusedProfileId,
      onOpen: (profile: ProfileInfo): void => {
        this.openProfile(profile);
      }
    })
  }

  @Builder
  reserveCards() {
    Row() {
      Text($r('app.string.status_backup')).fontSize(12).fontColor(MUTED)
      Blank()
      Text((this.profiles.length - 1).toString()).fontSize(12).fontColor(MUTED)
    }
    .width('100%')
    .margin({ top: 24, bottom: 8 })

    if (this.profiles.length > 1 && this.onOpenDetail !== undefined) {
      this.reserveWallet()
    } else if (this.profiles.length > 1) {
      ForEach(this.reserveProfiles(), (profile: ProfileInfo, index: number) => {
        ProfileCard({ profile, seed: this.seedOf(profile),
          onOpen: (item: ProfileInfo): void => { this.openProfile(item); } })
          .margin({ top: index === 0 ? 0 : 12 })
      }, (profile: ProfileInfo) => profile.id)
    } else {
      Button($r('app.string.action_import_backup'))
        .width('100%')
        .height(52)
        .fontSize(14)
        .fontColor(PRIMARY)
        .backgroundColor(SURFACE_2)
        .borderRadius(14)
        .margin({ top: 12 })
        .onClick(() => {
          this.openImport();
        })
    }
  }

  build() {
    Scroll(routesScroller) {
      Row() {
        Column() {
          if (this.profiles.length === 0) {
            this.emptyProfiles()
          } else {
            this.currentProfileCard()
            this.reserveCards()
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: PAGE_MAX_WIDTH })
        .padding({
          left: this.onOpenDetail !== undefined ? 14 : PAGE_PADDING,
          right: this.onOpenDetail !== undefined ? 14 : PAGE_PADDING,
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
