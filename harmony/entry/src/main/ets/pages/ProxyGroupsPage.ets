import { groupsScroller } from '../ui/NavigationScrollers';
import { BACKGROUND } from '../ui/Theme';
import { ProfileInfo } from '../vpn/VpnFiles';
import { ProfileNodes } from '../components/ProfileNodes';
import { EmptyState } from '../components/PagePatterns';

@Component
export struct ProxyGroupsPage {
  @Prop groupProfileId: string = '';
  @Consume('vpnProfiles') profiles: ProfileInfo[];
  @Consume('vpnActiveProfile') activeProfile: ProfileInfo | undefined;

  private profile(): ProfileInfo | undefined {
    return this.profiles.find((item: ProfileInfo) => item.id === this.groupProfileId) ??
      this.activeProfile ?? this.profiles[0];
  }

  private profileSafe(): ProfileInfo {
    return this.profile() ?? { id: '', title: '', nodes: [], selected: 0 };
  }

  build() {
    if (this.profile() === undefined) {
      Scroll(groupsScroller) {
        Column() {
          EmptyState({ artwork: $r('app.media.empty_profiles'), title: $r('app.string.groups_missing_config') })
        }
        .width('100%').alignItems(HorizontalAlign.Center)
      }
      .width('100%').height('100%').backgroundColor(BACKGROUND).align(Alignment.Top).scrollBar(BarState.Off)
    } else {
      ProfileNodes({ profile: this.profileSafe(), showGroups: true, stickySearch: true, listScroller: groupsScroller })
    }
  }
}
