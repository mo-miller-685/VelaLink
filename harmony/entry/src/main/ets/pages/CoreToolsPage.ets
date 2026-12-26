import { VpnRuntime } from '../model/VpnRuntime';
import { coreToolsScroller } from '../ui/NavigationScrollers';
import { EmptyState } from '../components/PagePatterns';
import { TermHelp } from '../components/TermHelp';
import { localizedText } from '../ui/LocalizedText';
import {
  BACKGROUND, BODY_SIZE, INK, LINE, MUTED, PAGE_BOTTOM_INSET, PAGE_PADDING, PAGE_TOP_PADDING, PRIMARY, SURFACE_2
} from '../ui/Theme';
import { CoreOperationReply, DnsAnswer, RuntimeProvider, RuntimeRule, VpnStatus } from '../vpn/VpnFiles';

const DNS_TYPES: SelectOption[] = [
  { value: 'A' }, { value: 'AAAA' }, { value: 'CNAME' }, { value: 'HTTPS' }, { value: 'MX' }, { value: 'TXT' },
  { value: 'NS' }, { value: 'SOA' }, { value: 'SRV' }, { value: 'CAA' }
];

const CORE_SECTIONS: Resource[] = [
  $r('app.string.core_runtime_rules'), $r('app.string.core_runtime_providers'), $r('app.string.core_runtime_dns')
];

const CORE_EXPLANATIONS: Resource[] = [
  $r('app.string.core_rules_help'), $r('app.string.core_providers_help'), $r('app.string.core_dns_help')
];

@Component
export struct CoreToolsPage {
  @Consume('appPageContentWidth') private pageContentWidth: number;
  @Prop initialSection: number = 0;
  @Consume('vpnRuntime') runtime: VpnRuntime;
  @Consume('vpnStatus') @Watch('sessionChanged') status: VpnStatus;
  @State private section: number = 0;
  @State private version: string = '';
  @State private busy: boolean = false;
  @State private message: string = '';
  @State private rules: RuntimeRule[] = [];
  @State private providers: RuntimeProvider[] = [];
  @State private page: number = 0;
  @State private pages: number = 1;
  @State private search: string = '';
  @State private domain: string = '';
  @State private dnsType: number = 0;
  @State private answer: DnsAnswer | undefined = undefined;
  private session: string = '';
  private visible: boolean = false;
  private ruleFilter: string = '';

  aboutToAppear(): void {
    this.visible = true;
    this.section = this.initialSection;
    this.initialize();
  }

  aboutToDisappear(): void {
    this.visible = false;
  }

  private async initialize(): Promise<void> {
    const version = await this.runtime.coreOperation('version');
    if (this.visible) {
      this.version = version.version ?? '';
      this.sessionChanged();
    }
  }

  private sessionChanged(): void {
    const session = this.status.phase === 'connected' ? this.status.id : '';
    if (session === this.session) {
      return;
    }
    this.session = session;
    this.page = 0;
    this.pages = 1;
    this.rules = [];
    this.providers = [];
    this.answer = undefined;
    this.message = '';
    if (session && this.visible && !this.busy) {
      this.refresh();
    }
  }

  private changeSection(section: number): void {
    this.section = section;
    this.message = '';
    this.refresh();
  }

  private async execute(action: string, value: string = ''): Promise<CoreOperationReply> {
    if (this.busy || !this.session) {
      return { error: '当前没有可用的会话' };
    }
    const session = this.session;
    this.busy = true;
    this.message = '';
    try {
      const result = await this.runtime.coreOperation(action, value);
      if (!this.visible || this.session !== session) {
        return { error: '会话已切换' };
      }
      this.message = result.error ?? '';
      return result;
    } finally {
      this.busy = false;
    }
  }

  private async refresh(page: number = 0): Promise<void> {
    if (this.section === 0) {
      const search = page === 0 ? this.search : this.ruleFilter;
      const result = await this.execute('rules', JSON.stringify({ search, page }));
      if (!result.error) {
        this.ruleFilter = search;
        this.rules = result.rules ?? [];
        this.pages = Math.max(1, Math.ceil((result.total ?? 0) / (result.pageSize ?? 60)));
        this.page = page;
      }
    } else if (this.section === 1) {
      const result = await this.execute('providers');
      if (!result.error) {
        this.providers = result.providers ?? [];
      }
    }
  }

  private async runProviderAction(provider: RuntimeProvider, action: string): Promise<void> {
    const result = await this.execute(action, provider.name);
    if (!result.error) {
      await this.refresh();
      if (!this.message) {
        this.message = localizedText(this.getUIContext(), action === 'checkProxyProvider' ?
          $r('app.string.core_health_complete') : $r('app.string.core_provider_updated'));
      }
    }
  }

  private async query(): Promise<void> {
    this.answer = undefined;
    const result = await this.execute('queryDNS',
      JSON.stringify({ name: this.domain.trim(), type: DNS_TYPES[this.dnsType].value }));
    if (!result.error) {
      this.answer = result.dns;
    }
  }

  private async flush(): Promise<void> {
    const result = await this.execute('flushDNS');
    if (!result.error) {
      this.answer = undefined;
      this.message = localizedText(this.getUIContext(), $r('app.string.core_dns_cleared'));
    }
  }

  @Builder
  ruleList() {
    Row({ space: 8 }) {
      Search({ value: this.search, placeholder: $r('app.string.core_search_rules') })
        .width('100%').height(44).maxLength(160).searchButton($r('app.string.action_search'))
        .onChange((value: string) => { this.search = value; })
        .onSubmit(() => {
          if (!this.busy) {
            this.refresh();
          }
        })
    }
    if (this.pages > 1) {
      Row({ space: 8 }) {
        Button($r('app.string.action_previous')).enabled(!this.busy && this.page > 0).onClick(() => { this.refresh(this.page - 1); })
        Text(`${this.page + 1} / ${this.pages}`).fontSize(13).fontColor(MUTED)
        Button($r('app.string.action_next')).enabled(!this.busy && this.page + 1 < this.pages).onClick(() => { this.refresh(this.page + 1); })
      }
      .width('100%').justifyContent(FlexAlign.SpaceBetween)
    }
    if (!this.busy && this.rules.length === 0) {
      EmptyState({ title: $r('app.string.core_empty_rules'), compact: true })
    }
    ForEach(this.rules, (rule: RuntimeRule) => {
      Column({ space: 4 }) {
        Text(`${rule.index}. ${rule.type}  ${rule.payload}`).fontSize(BODY_SIZE)
          .fontWeight(FontWeight.Medium).fontColor(INK).width('100%')
        Text($r('app.string.core_rule_hits', rule.target, String(rule.hits))).fontSize(12).fontColor(MUTED).width('100%')
      }
      .width('100%').padding({ top: 8, bottom: 8 }).border({ width: { bottom: 1 }, color: LINE })
    }, (rule: RuntimeRule) => `${rule.index}:${rule.type}:${rule.payload}:${rule.target}:${rule.hits}`)
  }

  @Builder
  providerList() {
    Button($r('app.string.action_refresh')).enabled(!this.busy).onClick(() => { this.refresh(); })
    if (!this.busy && this.providers.length === 0) {
      EmptyState({ title: $r('app.string.core_empty_providers'), compact: true })
    }
    ForEach(this.providers, (item: RuntimeProvider) => {
      Column({ space: 6 }) {
        Text(item.name).fontSize(BODY_SIZE).fontWeight(FontWeight.Medium).fontColor(INK).width('100%')
        Text(item.kind === 'Proxy' ? $r('app.string.core_proxy_provider_info', item.source, String(item.count)) :
          $r('app.string.core_rule_provider_info', item.source, String(item.count)))
          .fontSize(12).fontColor(MUTED).width('100%')
        if (item.updatedAt) {
          Text(new Date(item.updatedAt).toLocaleString()).fontSize(12).fontColor(MUTED).width('100%')
        }
        Row({ space: 8 }) {
          if (item.source === 'HTTP') {
            Button($r('app.string.action_update')).enabled(!this.busy).onClick(() => {
              this.runProviderAction(item, item.kind === 'Proxy' ? 'updateProxyProvider' : 'updateRuleProvider');
            })
          }
          if (item.kind === 'Proxy' && item.count > 0) {
            Button($r('app.string.action_health_check')).enabled(!this.busy).onClick(() => {
              this.runProviderAction(item, 'checkProxyProvider');
            })
          }
        }
        .width('100%')
      }
      .width('100%').padding({ top: 8, bottom: 10 }).border({ width: { bottom: 1 }, color: LINE })
    }, (item: RuntimeProvider) => `${item.kind}:${item.name}:${item.count}:${item.updatedAt ?? ''}`)
  }

  @Builder
  dnsRecords(label: Resource, records: string[]) {
    if (records.length > 0) {
      Text(label).fontSize(13).fontWeight(FontWeight.Medium).fontColor(INK).width('100%')
      Text(records.join('\n')).fontSize(13).fontFamily('monospace').fontColor(INK).copyOption(CopyOptions.LocalDevice)
        .width('100%').padding(12).borderRadius(12).backgroundColor(SURFACE_2)
    }
  }

  @Builder
  dnsPanel() {
    Row({ space: 8 }) {
      TextInput({ text: this.domain, placeholder: $r('app.string.dns_enter_domain') }).layoutWeight(1).maxLength(253)
        .enterKeyType(EnterKeyType.Search)
        .onChange((value: string) => { this.domain = value; })
        .onSubmit(() => { this.query(); })
      Select(DNS_TYPES).selected(this.dnsType).value(DNS_TYPES[this.dnsType].value)
        .onSelect((index: number) => { this.dnsType = index; })
    }
    Row({ space: 8 }) {
      Button($r('app.string.dns_lookup')).enabled(!this.busy && this.domain.trim().length > 0).onClick(() => { this.query(); })
      Button($r('app.string.dns_clear_cache')).enabled(!this.busy).onClick(() => { this.flush(); })
    }
    if (this.answer !== undefined) {
      Text(this.answer.status).fontSize(15).fontWeight(FontWeight.Medium).fontColor(INK).width('100%')
      this.dnsRecords($r('app.string.core_dns_answers'), this.answer.answers)
      this.dnsRecords($r('app.string.core_dns_authority'), this.answer.authority)
      this.dnsRecords($r('app.string.core_dns_additional'), this.answer.extra)
      if (this.answer.answers.length === 0) {
        Text($r('app.string.dns_empty_answer')).fontSize(13).fontColor(MUTED)
      }
    }
  }

  build() {
    Scroll(coreToolsScroller) {
      Column({ space: 12 }) {
        Text($r('app.string.core_tools_summary')).fontSize(14).fontColor(INK).width('100%')
        Text(this.status.phase === 'connected' ?
          $r('app.string.core_connected_version', this.version || '—') : $r('app.string.core_connect_hint'))
          .fontSize(13).fontColor(MUTED).width('100%')
        Row({ space: 8 }) {
          ForEach(CORE_SECTIONS, (label: Resource, index: number) => {
            Button(label).layoutWeight(1).height(44)
              .fontColor(this.section === index ? Color.White : INK)
              .backgroundColor(this.section === index ? PRIMARY : SURFACE_2)
              .enabled(!this.busy).onClick(() => { this.changeSection(index); })
          }, (_label: Resource, index: number) => String(index))
        }
        .width('100%')
        Row() {
          Text(CORE_SECTIONS[this.section]).fontSize(16).fontWeight(FontWeight.Medium).fontColor(INK).layoutWeight(1)
          TermHelp({ title: CORE_SECTIONS[this.section], explanation: CORE_EXPLANATIONS[this.section] })
        }
        .width('100%')
        if (this.status.phase !== 'connected') {
          EmptyState({ artwork: $r('app.media.empty_connections'), title: CORE_EXPLANATIONS[this.section], compact: true })
        } else {
          if (this.section === 0) {
            this.ruleList()
          } else if (this.section === 1) {
            this.providerList()
          } else {
            this.dnsPanel()
          }
          if (this.busy || this.message) {
            Text(this.busy ? $r('app.string.core_busy') : this.message).fontSize(13).fontColor(MUTED).width('100%')
          }
        }
      }
      .alignItems(HorizontalAlign.Start).width('100%').constraintSize({ maxWidth: this.pageContentWidth })
      .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: PAGE_TOP_PADDING, bottom: PAGE_BOTTOM_INSET })
    }
    .align(Alignment.Top).width('100%').height('100%').backgroundColor(BACKGROUND)
  }
}
