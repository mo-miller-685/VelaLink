import { common } from '@kit.AbilityKit';
import { emptySharedProfile, PlatformServices, PickOutcome, SharedProfile } from '../services/PlatformServices';
import { VpnRuntime } from '../model/VpnRuntime';
import { ROUTE_PREVIEW } from '../model/RouteParams';
import { importScroller } from '../ui/NavigationScrollers';
import {
  BACKGROUND,
  DANGER,
  INK,
  MUTED,
  PAGE_BOTTOM_INSET,
  PAGE_PADDING,
  PAGE_TOP_PADDING,
  PRIMARY,
  SURFACE_2
} from '../ui/Theme';
import { SettingRow } from '../components/SettingRow';

@Component
export struct ImportPage {
  @Consume('appPageContentWidth') private pageContentWidth: number;
  @Consume('importValue') @Watch('onImportValue') importValue: string;
  @Consume('importError') @Watch('onImportError') importError: string;
  @Consume('importSharedFile') importSharedFile: SharedProfile;
  @Consume('vpnRuntime') runtime: VpnRuntime;
  @Consume('vpnBusy') busy: string;
  @Consume('appStack') stack: NavPathStack;
  @State input: string = '';
  @State error: string = '';
  @State importing: boolean = false;

  aboutToAppear(): void {
    this.input = this.importValue;
    this.error = this.importError;
  }

  onImportValue(): void {
    this.input = this.importValue;
  }

  onImportError(): void {
    this.error = this.importError;
  }

  private submit(): void {
    const value = this.input.trim();
    if (value.length === 0 || this.importing || this.busy.length > 0) {
      return;
    }
    this.importing = true;
    this.error = '';
    this.runtime.importText(value).then((error: string) => {
      this.importing = false;
      if (error.length > 0) {
        this.error = error;
        return;
      }
      this.stack.replacePath(new NavPathInfo(ROUTE_PREVIEW, null), true);
    });
  }

  private chooseFile(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (context === undefined || this.importing || this.busy.length > 0) {
      return;
    }
    this.importing = true;
    this.error = '';
    PlatformServices.pickYaml(context).then((outcome: PickOutcome) => {
      if (outcome.cancelled) {
        this.importing = false;
        return;
      }
      if (outcome.error.length > 0) {
        this.importing = false;
        this.error = outcome.error;
        return;
      }
      this.importDocument(outcome.uri, outcome.name);
    });
  }

  private async importDocument(uri: string, name: string): Promise<void> {
    this.importing = true;
    this.error = '';
    try {
      const error = await this.runtime.importFile(uri, name);
      if (error) {
        this.error = error;
        return;
      }
      if (this.importSharedFile.uri === uri) {
        this.importSharedFile = emptySharedProfile();
      }
      this.stack.replacePath(new NavPathInfo(ROUTE_PREVIEW, null), true);
    } catch (error) {
      this.error = (error as Error).message || '无法读取配置文件';
    } finally {
      this.importing = false;
    }
  }

  build() {
    Scroll(importScroller) {
      Row() {
        Column({ space: 12 }) {
          if (this.importSharedFile.uri) {
            SettingRow({
              label: $r('app.string.config_read_shared_file'),
              detail: this.importSharedFile.name,
              onRowClick: (): void => {
                if (!this.importing && !this.busy) {
                  this.importDocument(this.importSharedFile.uri, this.importSharedFile.name);
                }
              }
            })
          }
          Text($r('app.string.config_subscription')).fontSize(16).fontWeight(FontWeight.Bold).fontColor(INK).width('100%')
          Text($r('app.string.config_import_input'))
            .fontSize(12)
            .fontColor(MUTED)
            .lineHeight(20)
            .width('100%')

          TextArea({ text: this.input, placeholder: 'https://' })
            .height(120)
            .fontSize(14)
            .fontColor(INK)
            .placeholderColor(MUTED)
            .backgroundColor(SURFACE_2)
            .borderRadius(14)
            .padding(12)
            .onChange((value: string) => {
              this.input = value;
            })

          Button({ type: ButtonType.Normal }) {
            if (this.importing || this.busy === 'import') {
              LoadingProgress().width(22).height(22).color(Color.White)
            } else {
              Text($r('app.string.config_read')).fontSize(14).fontColor(Color.White)
            }
          }
          .width('100%')
          .height(44)
          .borderRadius(22)
          .backgroundColor(PRIMARY)
          .enabled(!this.importing && this.busy.length === 0 && this.input.trim().length > 0)
          .onClick(() => {
            this.submit();
          })

          if (this.error.length > 0) {
            Text(this.error).fontSize(12).fontColor(DANGER).lineHeight(20).width('100%')
          }

          SettingRow({
            label: $r('app.string.config_local_file'),
            detail: '选择 YAML、JSON 或 TXT',
            onRowClick: (): void => {
              this.chooseFile();
            }
          })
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
