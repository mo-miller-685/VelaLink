import { SheetController } from '../model/SheetModels';
import { CoreToolsRoute, ROUTE_CORE_TOOLS } from '../model/RouteParams';
import { VpnRuntime } from '../model/VpnRuntime';
import { url } from '@kit.ArkTS';
import { domainPattern } from '../model/DomainRules';
import { dnsScroller } from '../ui/NavigationScrollers';
import {
  BACKGROUND,
  INK,
  LINE,
  MUTED,
  PAGE_BOTTOM_INSET,
  PAGE_PADDING,
  PAGE_TOP_PADDING,
  PRIMARY,
  SURFACE_2
} from '../ui/Theme';
import { DnsSettings, ModeLibrary } from '../vpn/VpnFiles';
import { SettingRow } from '../components/SettingRow';
import { TermHelp } from '../components/TermHelp';

function splitList(value: string): string[] {
  return value.split(',').map((item: string) => item.trim()).filter((item: string) => item.length > 0);
}

function validPolicyServer(value: string): boolean {
  if (value === 'system') {
    return true;
  }
  if (/^\d{1,3}(?:\.\d{1,3}){3}$/.test(value)) {
    return value.split('.').every((part: string) => Number(part) <= 255);
  }
  try {
    const endpoint = url.URL.parseURL(value.includes('://') ? value : `https://[${value}]/`);
    return endpoint.hostname.length > 0 && /^(https|tls|tcp|udp|quic|h3):$/.test(endpoint.protocol);
  } catch {
    return false;
  }
}

function parsePolicies(text: string): Record<string, string> | undefined {
  const policies: Record<string, string> = {};
  for (const row of text.split('\n')) {
    if (!row.trim()) {
      continue;
    }
    const separator = row.indexOf('=');
    const domain = row.slice(0, separator).trim().toLowerCase();
    const server = row.slice(separator + 1).trim();
    if (separator < 1 || !domainPattern(domain) || !validPolicyServer(server) || Object.keys(policies).includes(domain)) {
      return undefined;
    }
    policies[domain] = server;
  }
  return policies;
}

@Component
export struct DnsPage {
  @Consume('appPageContentWidth') private pageContentWidth: number;
  @Consume('vpnSettings') settings: ModeLibrary;
  @Consume('vpnRuntime') runtime: VpnRuntime;
  @Consume('sheetController') sheets: SheetController;
  @Consume('appStack') stack: NavPathStack;
  @Consume('vpnFamily') family: number;
  @State mode: string = 'redir-host';
  @State servers: string = '';
  @State fallback: string = '';
  @State policies: string = '';
  @State fakeIpFilter: string = '';
  @State sniffer: boolean = false;
  @State profileNetwork: boolean = false;
  @State saving: boolean = false;

  aboutToAppear(): void {
    this.mode = this.settings.dnsMode ?? 'redir-host';
    this.servers = (this.settings.dnsServers ?? []).join(', ');
    this.fallback = (this.settings.dnsFallback ?? []).join(', ');
    this.fakeIpFilter = (this.settings.fakeIpFilter ?? []).join(', ');
    this.sniffer = this.settings.sniffer ?? false;
    this.profileNetwork = this.settings.profileNetwork ?? false;
    const saved = this.settings.dnsPolicies ?? {};
    this.policies = Object.keys(saved).map((domain: string) => `${domain} = ${saved[domain]}`).join('\n');
  }

  private save(): void {
    if (this.saving) {
      return;
    }
    const policies = parsePolicies(this.policies);
    if (policies === undefined) {
      this.sheets.openMessage('DNS', '检查域名和服务器格式，每个域名只能配置一次。');
      return;
    }
    const payload: DnsSettings = {
      mode: this.mode,
      servers: splitList(this.servers),
      fallback: splitList(this.fallback),
      fakeIpFilter: splitList(this.fakeIpFilter),
      policies,
      sniffer: this.sniffer,
      profileNetwork: this.profileNetwork
    };
    this.saving = true;
    this.runtime.action('dns', JSON.stringify(payload)).then((error: string) => {
      this.saving = false;
      if (error.length > 0) {
        this.sheets.openMessage('DNS', error);
      }
    });
  }

  build() {
    Scroll(dnsScroller) {
      Row() {
        Column({ space: 12 }) {
          SettingRow({
            label: $r('app.string.dns_query_cache'),
            onRowClick: () => {
              const route: CoreToolsRoute = { section: 2 };
              this.stack.pushPath(new NavPathInfo(ROUTE_CORE_TOOLS, route), true);
            }
          })
          if (this.family === 0) {
            Row({ space: 12 }) {
              Column({ space: 4 }) {
                Text($r('app.string.dns_use_profile')).fontSize(15).fontColor(INK).width('100%')
                Text($r('app.string.dns_use_profile_hint'))
                  .fontSize(12).fontColor(MUTED).width('100%')
              }
              .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.profileNetwork }).selectedColor(PRIMARY)
                .onChange((enabled: boolean) => { this.profileNetwork = enabled; })
            }
            .width('100%')
          }
          Row() {
            Text($r('app.string.dns_mode')).fontSize(15).fontColor(INK).layoutWeight(1)
            TermHelp({ title: $r('app.string.dns_mode'), explanation: $r('app.string.dns_mode_help') })
            Select([{ value: 'redir-host' }, { value: 'fake-ip' }])
              .selected(this.mode === 'fake-ip' ? 1 : 0)
              .value(this.mode)
              .onSelect((index: number) => {
                this.mode = index === 1 ? 'fake-ip' : 'redir-host';
              })
          }
          .width('100%')
          .height(52)
          .border({ width: { bottom: 1 }, color: LINE })

          Text($r('app.string.dns_servers')).fontSize(12).fontColor(MUTED).width('100%')
          TextInput({ text: this.servers, placeholder: 'https://223.5.5.5/dns-query' })
            .height(48)
            .fontSize(14)
            .fontColor(INK)
            .backgroundColor(SURFACE_2)
            .borderRadius(12)
            .padding({ left: 12, right: 12 })
            .onChange((value: string) => {
              this.servers = value;
            })

          Text($r('app.string.dns_fallback')).fontSize(12).fontColor(MUTED).width('100%')
          TextInput({ text: this.fallback, placeholder: 'https://1.1.1.1/dns-query' })
            .height(48)
            .fontSize(14)
            .fontColor(INK)
            .backgroundColor(SURFACE_2)
            .borderRadius(12)
            .padding({ left: 12, right: 12 })
            .onChange((value: string) => {
              this.fallback = value;
            })

          Text($r('app.string.dns_fake_ip_filter')).fontSize(12).fontColor(MUTED).width('100%')
          TextInput({ text: this.fakeIpFilter, placeholder: '*.local, *.lan' })
            .height(48)
            .fontSize(14)
            .fontColor(INK)
            .backgroundColor(SURFACE_2)
            .borderRadius(12)
            .padding({ left: 12, right: 12 })
            .onChange((value: string) => {
              this.fakeIpFilter = value;
            })

          Text($r('app.string.dns_domain_servers')).fontSize(15).fontColor(INK).width('100%')
          Text($r('app.string.dns_domain_servers_hint')).fontSize(12).fontColor(MUTED).width('100%')
          TextArea({ text: this.policies, placeholder: '+.example.com = https://1.1.1.1/dns-query' })
            .height(112).fontSize(14).fontColor(INK).backgroundColor(SURFACE_2).borderRadius(12)
            .onChange((value: string) => { this.policies = value; })

          Row() {
            Column({ space: 3 }) {
              Text($r('app.string.dns_sniffing')).fontSize(15).fontColor(INK)
              Text($r('app.string.dns_sniffing_hint')).fontSize(12).fontColor(MUTED)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.sniffer })
              .selectedColor(PRIMARY)
              .onChange((isOn: boolean) => {
                this.sniffer = isOn;
              })
          }
          .width('100%')
          .height(60)

          Button({ type: ButtonType.Normal }) {
            if (this.saving) {
              LoadingProgress().width(22).height(22).color(Color.White)
            } else {
              Text($r('app.string.dns_save')).fontSize(15).fontColor(Color.White)
            }
          }
          .width('100%')
          .height(48)
          .borderRadius(14)
          .backgroundColor(PRIMARY)
          .enabled(!this.saving)
          .onClick(() => {
            this.save();
          })

          Text($r('app.string.network_next_session')).fontSize(12).fontColor(MUTED).width('100%')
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
