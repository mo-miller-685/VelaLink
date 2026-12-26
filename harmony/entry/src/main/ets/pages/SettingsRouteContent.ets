import { ROUTE_CONNECTIONS, ROUTE_DNS, ROUTE_IMPORT, ROUTE_MANAGE, ROUTE_PREVIEW,
  ROUTE_PROFILE } from '../model/RouteParams';
import { DnsPage } from './DnsPage';
import { ActiveConnectionsPage } from './ConnectionPages';
import { ImportPage } from './ImportPage';
import { ManageProfilesPage, ProfileDetailPage } from './ProfilePages';
import { ProfilePreviewPage } from './ProfilePreviewPage';

@Component
export struct SettingsRouteContent {
  @Provide({ allowOverride: 'appStack' }) routeStack: NavPathStack = new NavPathStack();
  @Prop name: string = '';
  @Prop profileId: string = '';
  @Prop profileIndex: number = 0;

  build() {
    if (this.name === ROUTE_MANAGE) {
      ManageProfilesPage()
    } else if (this.name === ROUTE_DNS) {
      DnsPage()
    } else if (this.name === ROUTE_IMPORT) {
      ImportPage()
    } else if (this.name === ROUTE_PREVIEW) {
      ProfilePreviewPage()
    } else if (this.name === ROUTE_PROFILE) {
      ProfileDetailPage({ profileId: this.profileId, profileIndex: this.profileIndex })
    } else if (this.name === ROUTE_CONNECTIONS) {
      ActiveConnectionsPage()
    }
  }
}
