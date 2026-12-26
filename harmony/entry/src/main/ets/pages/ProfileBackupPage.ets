import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import { EmptyState, SectionHeading } from '../components/PagePatterns';
import { SettingRow } from '../components/SettingRow';
import { TermHelp } from '../components/TermHelp';
import { ROUTE_WEBDAV, WebDavRoute } from '../model/RouteParams';
import { SheetController } from '../model/SheetModels';
import { VpnRuntime } from '../model/VpnRuntime';
import { PlatformServices } from '../services/PlatformServices';
import { profileArchive, readWebDavCredentials, removeWebDavCredentials, restoreProfileArchive,
  saveWebDavCredentials, WebDavCard, WebDavCredentials, webDavCards, webDavEndpoint } from '../services/WebDavProfiles';
import { localizedText } from '../ui/LocalizedText';
import { backupScroller, webDavScroller } from '../ui/NavigationScrollers';
import { BACKGROUND, DANGER, INK, MUTED, PAGE_BOTTOM_INSET, PAGE_PADDING, PAGE_TOP_PADDING,
  PRIMARY, SURFACE, SURFACE_2 } from '../ui/Theme';
import { MAX_PROFILE_ARCHIVE } from '../vpn/VpnFiles';

@Component
export struct ProfileBackupPage {
  @Consume('appPageContentWidth') private pageContentWidth: number;
  stack: NavPathStack = new NavPathStack();
  @Consume('vpnRuntime') runtime: VpnRuntime;
  @Consume('sheetController') sheets: SheetController;
  @StorageProp('webDavCards') private cards: string = '[]';
  @State private busy: boolean = false;
  @State private result: ResourceStr = '';

  private open(id: string): void {
    const route: WebDavRoute = { id };
    this.stack.pushPath(new NavPathInfo(ROUTE_WEBDAV, route), true);
  }

  private async local(save: boolean): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (this.busy || context === undefined) {
      return;
    }
    this.busy = true;
    this.result = '';
    try {
      if (save) {
        const stamp = new Date().toISOString().slice(0, 10);
        const output = await PlatformServices.saveDocument(context, `VelaLink-${stamp}.json`, profileArchive(this.runtime));
        if (output.error) {
          throw new Error(output.error);
        }
        if (output.saved) {
          this.result = $r('app.string.backup_saved');
        }
        return;
      }
      const picked = await PlatformServices.pickYaml(context);
      if (picked.error) {
        throw new Error(picked.error);
      }
      if (picked.uri) {
        const info = await fileIo.stat(picked.uri);
        if (info.size <= 0 || info.size > MAX_PROFILE_ARCHIVE) {
          throw new Error(localizedText(this.getUIContext(), $r('app.string.backup_size_error')));
        }
        await restoreProfileArchive(this.runtime, await fileIo.readText(picked.uri, { length: info.size }));
        this.result = $r('app.string.backup_restored');
      }
    } catch (error) {
      const ui = this.getUIContext();
      this.sheets.openMessage(localizedText(ui, $r('app.string.title_backup')),
        (error as Error).message || localizedText(ui, $r('app.string.backup_error')));
    } finally {
      this.busy = false;
    }
  }

  build() {
    Scroll(backupScroller) {
      Column({ space: 12 }) {
        SectionHeading({ title: $r('app.string.backup_local') })
        Text($r('app.string.backup_local_hint')).fontSize(13).fontColor(MUTED).width('100%')
        SettingRow({ label: $r('app.string.backup_export'), symbol: $r('sys.symbol.archivebox'),
          onRowClick: () => this.local(true) })
        SettingRow({ label: $r('app.string.backup_restore'), symbol: $r('sys.symbol.folder'),
          onRowClick: () => this.local(false) })
        if (this.busy || this.result) {
          Text(this.busy ? $r('app.string.backup_busy') : this.result).fontSize(13).fontColor(MUTED).width('100%')
        }
        Row() {
          Text('WebDAV').fontSize(17).fontWeight(FontWeight.Medium).fontColor(INK).layoutWeight(1)
          TermHelp({ title: 'WebDAV', explanation: $r('app.string.webdav_help') })
        }
        .width('100%')
        if (webDavCards(this.cards).length === 0) {
          EmptyState({ title: $r('app.string.webdav_empty'), compact: true })
        }
        GridRow({ columns: 2, gutter: 10, breakpoints: { reference: BreakpointsReference.ComponentSize, value: ['540vp'] } }) {
          ForEach(webDavCards(this.cards), (card: WebDavCard) => {
            GridCol({ span: { xs: 2, sm: 1 } }) {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 12 }) {
                  SymbolGlyph($r('sys.symbol.archivebox')).fontSize(21).fontColor([PRIMARY])
                  Column({ space: 5 }) {
                    Text(card.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor(INK)
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(card.host).fontSize(13).fontColor(MUTED).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start).layoutWeight(1)
                  SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(17).fontColor([MUTED])
                }
                .width('100%').padding(14)
              }
              .width('100%').padding(0).borderRadius(16).backgroundColor(SURFACE)
              .onClick(() => this.open(card.id))
            }
          }, (card: WebDavCard) => card.id + ':' + card.name + ':' + card.host)
        }
        .width('100%')
        Button($r('app.string.webdav_add')).height(44).width('100%').fontColor(PRIMARY).backgroundColor(SURFACE_2)
          .onClick(() => this.open(''))
      }
      .width('100%').constraintSize({ maxWidth: this.pageContentWidth })
      .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: PAGE_TOP_PADDING, bottom: PAGE_BOTTOM_INSET })
    }
    .width('100%').height('100%').align(Alignment.Top).backgroundColor(BACKGROUND)
  }
}

@Component
export struct WebDavProfilePage {
  @Prop profileId: string = '';
  @Consume('appPageContentWidth') private pageContentWidth: number;
  stack: NavPathStack = new NavPathStack();
  @Consume('vpnRuntime') runtime: VpnRuntime;
  @StorageLink('webDavCards') private cards: string = '[]';
  @State private name: string = '';
  @State private endpoint: string = '';
  @State private username: string = '';
  @State private password: string = '';
  @State private busy: boolean = false;
  @State private result: ResourceStr = '';
  private visible: boolean = false;

  aboutToAppear(): void {
    this.visible = true;
    if (this.profileId) {
      this.load();
    }
  }

  aboutToDisappear(): void {
    this.visible = false;
  }

  private close(): void {
    const names = this.stack.getAllPathName();
    if (this.visible && names[names.length - 1] === ROUTE_WEBDAV) {
      this.stack.pop(undefined, true);
    }
  }

  private async load(): Promise<void> {
    this.busy = true;
    try {
      this.name = webDavCards(this.cards).find((card: WebDavCard) => card.id === this.profileId)?.name ?? '';
      const credentials = await readWebDavCredentials(this.profileId);
      this.endpoint = credentials.endpoint;
      this.username = credentials.username;
      this.password = credentials.password;
    } catch {
      this.result = $r('app.string.webdav_load_error');
    } finally {
      this.busy = false;
    }
  }

  private credentials(endpoint: string): WebDavCredentials {
    return { endpoint, username: this.username, password: this.password };
  }

  private async save(): Promise<void> {
    const endpoint = webDavEndpoint(this.endpoint);
    if (this.busy || endpoint === undefined || !this.name.trim()) {
      this.result = $r('app.string.webdav_required');
      return;
    }
    this.busy = true;
    try {
      const id = this.profileId || util.generateRandomUUID();
      await saveWebDavCredentials(id, this.credentials(endpoint.toString()));
      const card: WebDavCard = { id, name: this.name.trim(), host: endpoint.host };
      const cards = webDavCards(this.cards);
      const index = cards.findIndex((item: WebDavCard) => item.id === id);
      if (index < 0) {
        cards.push(card);
      } else {
        cards[index] = card;
      }
      this.cards = JSON.stringify(cards);
      this.close();
    } catch {
      this.result = $r('app.string.webdav_save_error');
    } finally {
      this.busy = false;
    }
  }

  private async remove(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await removeWebDavCredentials(this.profileId);
      this.cards = JSON.stringify(webDavCards(this.cards).filter((card: WebDavCard) => card.id !== this.profileId));
      this.close();
    } catch {
      this.result = $r('app.string.webdav_save_error');
    } finally {
      this.busy = false;
    }
  }

  private confirmRemove(): void {
    this.getUIContext().getPromptAction().showDialog({
      title: $r('app.string.webdav_remove'), message: $r('app.string.webdav_remove_hint'),
      buttons: [{ text: $r('app.string.action_cancel'), color: $r('app.color.ink') },
        { text: $r('app.string.action_remove'), color: $r('app.color.danger') }]
    }).then((result) => {
      if (result.index === 1) {
        this.remove();
      }
    }).catch(() => {});
  }

  private async remote(upload: boolean): Promise<void> {
    const endpoint = webDavEndpoint(this.endpoint);
    if (this.busy || endpoint === undefined) {
      this.result = $r('app.string.webdav_endpoint_error');
      return;
    }
    this.busy = true;
    this.result = '';
    let request: http.HttpRequest | undefined;
    try {
      const headers: Record<string, string> = { 'Content-Type': 'application/json' };
      if (this.username || this.password) {
        const credentials = new util.TextEncoder().encodeInto(`${this.username}:${this.password}`);
        headers['Authorization'] = 'Basic ' + new util.Base64Helper().encodeToStringSync(credentials);
      }
      request = http.createHttp();
      const response = await request.request(endpoint.toString(), {
        method: upload ? http.RequestMethod.PUT : http.RequestMethod.GET, header: headers,
        extraData: upload ? profileArchive(this.runtime) : undefined,
        expectDataType: http.HttpDataType.STRING, maxLimit: MAX_PROFILE_ARCHIVE, maxRedirects: 0,
        connectTimeout: 8000, readTimeout: 15000
      });
      if (response.responseCode < 200 || response.responseCode >= 300) {
        this.result = $r('app.string.webdav_http_error', String(response.responseCode));
      } else if (upload) {
        this.result = $r('app.string.webdav_uploaded');
      } else if (typeof response.result === 'string') {
        await restoreProfileArchive(this.runtime, response.result);
        this.result = $r('app.string.backup_restored');
      } else {
        this.result = $r('app.string.backup_error');
      }
    } catch {
      this.result = $r('app.string.backup_error');
    } finally {
      request?.destroy();
      this.busy = false;
    }
  }

  build() {
    Scroll(webDavScroller) {
      Column({ space: 12 }) {
        Row() {
          Text($r('app.string.webdav_connection')).fontSize(17).fontWeight(FontWeight.Medium).fontColor(INK).layoutWeight(1)
          TermHelp({ title: 'WebDAV', explanation: $r('app.string.webdav_help') })
        }
        .width('100%')
        TextInput({ text: this.name, placeholder: $r('app.string.webdav_name') })
          .maxLength(80).enabled(!this.busy).onChange((value: string) => { this.name = value; })
        TextInput({ text: this.endpoint, placeholder: 'https://example.com/VelaLink.json' })
          .type(InputType.URL).enabled(!this.busy).onChange((value: string) => { this.endpoint = value; })
        TextInput({ text: this.username, placeholder: $r('app.string.backup_username') })
          .enabled(!this.busy).onChange((value: string) => { this.username = value; })
        TextInput({ text: this.password, placeholder: $r('app.string.backup_password') }).type(InputType.Password)
          .enabled(!this.busy).onChange((value: string) => { this.password = value; })
        Button($r('app.string.action_save')).height(44).width('100%').backgroundColor(PRIMARY).enabled(!this.busy)
          .onClick(() => { this.save(); })
        Row({ space: 8 }) {
          Button($r('app.string.backup_write')).layoutWeight(1).height(44).fontColor(INK).backgroundColor(SURFACE_2)
            .enabled(!this.busy && !!this.endpoint).onClick(() => this.remote(true))
          Button($r('app.string.backup_download')).layoutWeight(1).height(44).fontColor(INK).backgroundColor(SURFACE_2)
            .enabled(!this.busy && !!this.endpoint).onClick(() => this.remote(false))
        }
        .width('100%')
        if (this.profileId) {
          Button($r('app.string.webdav_remove')).height(44).fontColor(DANGER).backgroundColor(Color.Transparent)
            .enabled(!this.busy).onClick(() => this.confirmRemove())
        }
        if (this.busy || this.result) {
          Text(this.busy ? $r('app.string.backup_busy') : this.result).fontSize(13).fontColor(MUTED).width('100%')
        }
      }
      .width('100%').constraintSize({ maxWidth: this.pageContentWidth })
      .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: PAGE_TOP_PADDING, bottom: PAGE_BOTTOM_INSET })
    }
    .width('100%').height('100%').align(Alignment.Top).backgroundColor(BACKGROUND)
  }
}
