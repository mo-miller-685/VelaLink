import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { ProfileActionCommand, SheetController } from '../model/SheetModels';
import { VpnRuntime } from '../model/VpnRuntime';
import { PlatformServices } from '../services/PlatformServices';
import { profileSourceScroller } from '../ui/NavigationScrollers';
import { BACKGROUND, INK, MUTED, PAGE_BOTTOM_INSET, PAGE_MAX_WIDTH, PAGE_PADDING, PAGE_TOP_PADDING,
  PRIMARY, SURFACE_2, TWO_COLUMN_MIN_WIDTH, WIDE_TEXT_MAX_WIDTH } from '../ui/Theme';
import { profileDocumentName, profileDocumentSuffix, ProfileGroupEdit, ProfileInfo, ProfileSource,
  ProxyGroupInfo } from '../vpn/VpnFiles';

const PAGE_CHARACTERS = 8192;
const RULE_TYPES: SelectOption[] = [
  { value: 'DOMAIN-SUFFIX' }, { value: 'DOMAIN' }, { value: 'DOMAIN-KEYWORD' }, { value: 'DOMAIN-WILDCARD' },
  { value: 'IP-CIDR' }, { value: 'IP-CIDR6' }, { value: 'SRC-IP-CIDR' }, { value: 'DST-PORT' },
  { value: 'SRC-PORT' }, { value: 'NETWORK' }, { value: 'RULE-SET' }
];
const GROUP_TYPES: SelectOption[] = [
  { value: 'select' }, { value: 'url-test' }, { value: 'fallback' }, { value: 'load-balance' }
];

function sourcePages(text: string): string[] {
  const pages: string[] = [];
  let start = 0;
  while (start < text.length) {
    let end = Math.min(start + PAGE_CHARACTERS, text.length);
    if (end < text.length) {
      const lineEnd = text.slice(start, end).lastIndexOf('\n');
      if (lineEnd >= PAGE_CHARACTERS / 2) {
        end = start + lineEnd + 1;
      } else {
        const last = text.charCodeAt(end - 1);
        if (last >= 0xd800 && last <= 0xdbff) {
          end--;
        }
      }
    }
    pages.push(text.slice(start, end));
    start = end;
  }
  return pages;
}

@Component
export struct ProfileSourcePage {
  @Prop profileId: string = '';
  @Prop initialSection: number = 0;
  @Consume('vpnRuntime') runtime: VpnRuntime;
  @Consume('sheetController') sheets: SheetController;
  @Consume('vpnProfiles') profiles: ProfileInfo[];
  @Consume('appWindowWidth') private windowWidth: number;
  @State private title: string = '';
  @State private pages: string[] = [];
  @State private page: number = 0;
  @State private error: string = '';
  @State private saving: boolean = false;
  @State private section: number = 0;
  @State private editor: string = '';
  @State private overrides: string = '';
  @State private initialOverrides: string = '';
  @State private result: string = '';
  @State private ruleType: number = 0;
  @State private rulePayload: string = '';
  @State private ruleTarget: string = 'DIRECT';
  @State private showRuleForm: boolean = false;
  @State private groupName: string = '';
  @State private groupType: string = 'select';
  @State private groupMembers: string = '';
  @State private existingGroup: boolean = false;
  private original: string = '';
  private source?: ProfileSource;
  private suffix: string = '';
  private visible: boolean = false;

  aboutToAppear(): void {
    this.visible = true;
    this.section = this.initialSection;
    this.load();
  }

  aboutToDisappear(): void {
    this.visible = false;
  }

  private async load(): Promise<void> {
    try {
      const source = await this.runtime.readProfileSource(this.profileId);
      if (!this.visible) {
        return;
      }
      const text = util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(new Uint8Array(source.bytes));
      this.suffix = profileDocumentSuffix(text);
      this.source = source;
      this.title = source.title;
      this.original = text;
      this.editor = text;
      this.overrides = source.overrides;
      this.initialOverrides = source.overrides;
      this.pages = sourcePages(text);
    } catch {
      if (this.visible) {
        this.error = '无法读取该配置原文，请返回配置详情后重试。';
      }
    }
  }

  private async save(): Promise<void> {
    const source = this.source;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (this.saving || source === undefined || context === undefined) {
      return;
    }
    this.saving = true;
    try {
      const result = await PlatformServices.saveDocument(context, profileDocumentName(source.title, this.suffix),
        source.bytes);
      if (!this.visible) {
        return;
      }
      if (result.saved) {
        this.sheets.openMessage('导出配置', '已导出配置原文');
      } else if (result.error) {
        this.sheets.openMessage('导出配置', result.error);
      }
    } finally {
      this.saving = false;
    }
  }

  private changePage(page: number): void {
    this.page = page;
    profileSourceScroller.scrollEdge(Edge.Top);
  }

  private async saveChanges(): Promise<void> {
    if (this.saving) {
      return;
    }
    const rules = this.section === 2;
    const text = rules ? this.overrides : this.editor;
    const command: ProfileActionCommand = { id: this.profileId, index: 0, text };
    this.saving = true;
    try {
      const error = await this.runtime.action(rules ? 'saveRuleOverrides' : 'saveProfileCopy', JSON.stringify(command));
      if (!this.visible) {
        return;
      }
      if (error) {
        this.sheets.openMessage('保存配置', error);
        return;
      }
      if (rules) {
        this.initialOverrides = text;
      }
      this.result = rules ? '规则已保存，下次连接时生效' : '副本已添加到配置列表';
    } finally {
      this.saving = false;
    }
  }

  private ruleTargets(): SelectOption[] {
    const profile = this.profiles.find((item: ProfileInfo) => item.id === this.profileId);
    const groups = (profile?.groups ?? []).map((group: ProxyGroupInfo) => group.name);
    const targets = new Set(['DIRECT', 'REJECT', 'REJECT-DROP'].concat(groups, profile?.nodes ?? []));
    return Array.from(targets).filter((target: string) => target.length > 0 && !target.includes(','))
      .map((target: string): SelectOption => ({ value: target }));
  }

  private addRule(): void {
    const payload = this.rulePayload.trim();
    if (!payload || payload.includes(',') || payload.includes('\n')) {
      this.result = '每条规则只接受一个匹配项';
      return;
    }
    const row = RULE_TYPES[this.ruleType].value + ',' + payload + ',' + this.ruleTarget;
    this.overrides = this.overrides.trim() ? this.overrides.trim() + '\n' + row : row;
    this.rulePayload = '';
    this.showRuleForm = false;
    this.result = '';
  }

  private groupOptions(): SelectOption[] {
    const profile = this.profiles.find((item: ProfileInfo) => item.id === this.profileId);
    return [{ value: '新建代理组' } as SelectOption].concat(
      (profile?.groups ?? []).map((group: ProxyGroupInfo): SelectOption => ({ value: group.name })));
  }

  private async openGroup(index: number, name: string): Promise<void> {
    this.result = '';
    if (index === 0) {
      this.existingGroup = false;
      this.groupName = '';
      this.groupType = 'select';
      this.groupMembers = '';
      return;
    }
    this.saving = true;
    try {
      const command: ProfileActionCommand = { id: this.profileId, index: 0, text: name };
      const result = await this.runtime.coreOperation('readGroup', JSON.stringify(command));
      if (!this.visible) {
        return;
      }
      if (result.groupEdit === undefined) {
        this.result = result.error ?? '无法读取代理组';
        return;
      }
      this.existingGroup = result.groupEdit.existing;
      this.groupName = result.groupEdit.name;
      this.groupType = result.groupEdit.type;
      this.groupMembers = (result.groupEdit.members ?? []).join('\n');
    } finally {
      this.saving = false;
    }
  }

  private async saveGroup(): Promise<void> {
    if (this.saving) {
      return;
    }
    const members = this.groupMembers.split('\n').map((name: string) => name.trim()).filter((name: string) => !!name);
    const group: ProfileGroupEdit = {
      name: this.groupName.trim(),
      type: this.groupType,
      members,
      existing: this.existingGroup
    };
    const command: ProfileActionCommand = { id: this.profileId, index: 0, text: JSON.stringify(group) };
    this.saving = true;
    try {
      const error = await this.runtime.action('saveProxyGroup', JSON.stringify(command));
      if (this.visible) {
        this.result = error || '配置副本已添加到线路库';
      }
    } finally {
      this.saving = false;
    }
  }

  @Builder
  groupPanel() {
    Select(this.groupOptions()).value(this.existingGroup ? this.groupName : '新建代理组')
      .enabled(!this.saving).onSelect((index: number, name: string) => { this.openGroup(index, name); })
    Row({ space: 8 }) {
      TextInput({ text: this.groupName, placeholder: $r('app.string.groups_name') }).maxLength(100).layoutWeight(1)
        .enabled(!this.existingGroup && !this.saving).onChange((name: string) => { this.groupName = name; })
      Select(GROUP_TYPES).value(this.groupType).enabled(!this.saving)
        .onSelect((_index: number, type: string) => { this.groupType = type; })
    }
    Text('每行填写一个现有节点、代理组或 DIRECT。').fontSize(13).fontColor(MUTED).width('100%')
    TextArea({ text: this.groupMembers, placeholder: 'DIRECT' }).width('100%').layoutWeight(1)
      .fontColor(INK).backgroundColor(SURFACE_2).enabled(!this.saving)
      .onChange((members: string) => { this.groupMembers = members; })
    if (this.result) {
      Text(this.result).fontSize(13).fontColor(MUTED).width('100%')
    }
    Button(this.saving ? '正在保存…' : '保存为本地副本')
      .width('100%').height(46).borderRadius(14).backgroundColor(PRIMARY)
      .enabled(!this.saving && this.groupName.trim().length > 0)
      .onClick(() => { this.saveGroup(); })
  }

  @Builder
  editorPanel() {
    if (this.section === 2) {
      Text('由上至下匹配，优先于订阅规则。每行一条，可选择节点或代理组作为出站。')
        .fontSize(13).fontColor(MUTED).width('100%')
      if (this.showRuleForm) {
        Row({ space: 8 }) {
          Select(RULE_TYPES).selected(this.ruleType).value(RULE_TYPES[this.ruleType].value)
            .onSelect((index: number) => { this.ruleType = index; })
          Select(this.ruleTargets()).value(this.ruleTarget)
            .onSelect((_index: number, value: string) => { this.ruleTarget = value; })
            .layoutWeight(1)
        }
        Row({ space: 8 }) {
          TextInput({ text: this.rulePayload, placeholder: $r('app.string.rules_payload') })
            .layoutWeight(1).maxLength(256)
            .onChange((value: string) => { this.rulePayload = value; })
          Button($r('app.string.rules_insert')).enabled(!this.saving).onClick(() => { this.addRule(); })
        }
      } else {
        Button($r('app.string.rules_add')).width('100%').enabled(!this.saving)
          .onClick(() => { this.showRuleForm = true; })
      }
    }
    TextArea({
      text: this.section === 1 ? this.editor : this.overrides,
      placeholder: 'DOMAIN-SUFFIX,example.com,DIRECT\nDOMAIN,ads.example.com,REJECT'
    })
      .fontFamily('monospace').fontSize(14).fontColor(INK)
      .backgroundColor(SURFACE_2).borderRadius(12)
      .width('100%').layoutWeight(1)
      .onChange((value: string) => {
        this.result = '';
        if (this.section === 1) {
          this.editor = value;
        } else {
          this.overrides = value;
        }
      })
    if (this.result) {
      Text(this.result).fontSize(13).fontColor(MUTED).width('100%')
    }
    Button(this.saving ? '正在保存…' : (this.section === 1 ? '保存为本地副本' : '保存规则'))
      .width('100%').height(46).borderRadius(14).backgroundColor(PRIMARY)
      .enabled(!this.saving && (this.section === 1 ? this.editor !== this.original && this.editor.trim().length > 0 :
        this.overrides !== this.initialOverrides))
      .onClick(() => this.saveChanges())
  }

  build() {
    Column({ space: 10 }) {
      if (this.error || this.pages.length === 0) {
        Text(this.error || '正在读取配置原文…')
          .fontSize(14)
          .fontColor(MUTED)
          .width('100%')
      } else {
        Row({ space: 8 }) {
          Text(this.title)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(INK)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (this.section === 0) {
            Button(this.saving ? '正在导出' : '导出文件')
              .fontColor(PRIMARY)
              .backgroundColor(Color.Transparent)
              .enabled(!this.saving)
              .onClick(() => this.save())
          }
        }
        .width('100%')

        Row({ space: 8 }) {
          ForEach(['原文', '编辑', '规则覆写', '代理组'], (label: string, index: number) => {
            Button(label)
              .layoutWeight(1).height(36).fontSize(13)
              .fontColor(this.section === index ? Color.White : INK)
              .backgroundColor(this.section === index ? PRIMARY : SURFACE_2)
              .enabled(!this.saving)
              .onClick(() => {
                this.section = index;
                this.result = '';
              })
          }, (label: string) => label)
        }
        .width('100%')

        if (this.section === 3) {
          this.groupPanel()
        } else if (this.section > 0) {
          this.editorPanel()
        } else {
        if (this.pages.length > 1) {
          Row({ space: 8 }) {
            Button($r('app.string.action_previous')).enabled(this.page > 0).onClick(() => this.changePage(this.page - 1))
            Text(`第 ${this.page + 1} / ${this.pages.length} 页`).fontSize(13).fontColor(MUTED)
            Button($r('app.string.action_next')).enabled(this.page + 1 < this.pages.length).onClick(() => this.changePage(this.page + 1))
          }
          .width('100%')
          .justifyContent(FlexAlign.SpaceBetween)
        }

        Scroll(profileSourceScroller) {
          Text(this.pages[this.page] ?? '')
            .width('100%')
            .padding(12)
            .fontSize(13)
            .fontFamily('monospace')
            .fontColor(INK)
            .wordBreak(WordBreak.BREAK_ALL)
            .backgroundColor(SURFACE_2)
            .borderRadius(12)
        }
        .width('100%')
        .layoutWeight(1)
        .align(Alignment.TopStart)
        }
      }
    }
    .width('100%')
    .height('100%')
    .constraintSize({ maxWidth: this.windowWidth >= TWO_COLUMN_MIN_WIDTH ? WIDE_TEXT_MAX_WIDTH : PAGE_MAX_WIDTH })
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: PAGE_TOP_PADDING, bottom: PAGE_BOTTOM_INSET })
    .backgroundColor(BACKGROUND)
  }
}
