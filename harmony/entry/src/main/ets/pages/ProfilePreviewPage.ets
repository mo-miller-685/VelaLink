import { ProfileInfo } from '../vpn/VpnFiles';
import { SheetController } from '../model/SheetModels';
import { VpnRuntime } from '../model/VpnRuntime';
import { previewScroller } from '../ui/NavigationScrollers';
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
import { ProfileCard } from '../components/ProfileCard';
import { SettingRow } from '../components/SettingRow';

function emptyProfile(): ProfileInfo {
  return { id: '', title: '', nodes: [], selected: 0 };
}

@Component
export struct ProfilePreviewPage {
  @Consume('appPageContentWidth') private pageContentWidth: number;
  @Consume('vpnCandidate') @Watch('onCandidate') candidate: ProfileInfo | undefined;
  @Consume('vpnRuntime') runtime: VpnRuntime;
  @Consume('sheetController') sheets: SheetController;
  @Consume('appStack') stack: NavPathStack;
  @Consume('vpnBusy') busy: string;
  @State name: string = '';
  @State error: string = '';
  @State confirming: boolean = false;

  aboutToAppear(): void {
    const candidate = this.candidate;
    if (candidate !== undefined) {
      this.name = candidate.title;
    }
  }

  onCandidate(): void {
    const candidate = this.candidate;
    if (candidate !== undefined && this.name.length === 0) {
      this.name = candidate.title;
    }
  }

  private candidateSafe(): ProfileInfo {
    const candidate = this.candidate;
    return candidate !== undefined ? candidate : emptyProfile();
  }

  private seedOf(profile: ProfileInfo): number {
    return Math.abs(profile.style ?? 0) % 40;
  }

  private confirm(): void {
    if (this.confirming || this.busy.length > 0) {
      return;
    }
    this.confirming = true;
    this.error = '';
    this.runtime.action('confirm', this.name.trim()).then((error: string) => {
      this.confirming = false;
      if (error.length > 0) {
        this.error = error;
        return;
      }
      this.stack.pop(undefined, true);
    });
  }

  build() {
    Scroll(previewScroller) {
      Row() {
        Column({ space: 12 }) {
          if (this.candidate === undefined) {
            Text($r('app.string.config_none_pending')).fontSize(14).fontColor(MUTED).width('100%')
            Button($r('app.string.action_back'))
              .height(44)
              .fontSize(14)
              .backgroundColor(SURFACE_2)
              .fontColor(INK)
              .borderRadius(22)
              .onClick(() => {
                this.stack.pop(undefined, true);
              })
          } else {
            ProfileCard({
              profile: this.candidateSafe(),
              seed: this.seedOf(this.candidateSafe()),
              front: true,
              preview: true,
              onOpen: (_profile: ProfileInfo): void => {}
            })

            Text($r('app.string.config_name')).fontSize(12).fontColor(MUTED).width('100%')
            TextInput({ text: this.name, placeholder: $r('app.string.config_name') })
              .height(48)
              .fontSize(15)
              .fontColor(INK)
              .backgroundColor(SURFACE_2)
              .borderRadius(12)
              .padding({ left: 12, right: 12 })
              .onChange((value: string) => {
                this.name = value;
              })

            SettingRow({
              label: $r('app.string.config_source'),
              detail: this.candidateSafe().source ?? '—',
              showChevron: false,
              onRowClick: (): void => {}
            })
            SettingRow({
              label: $r('app.string.config_nodes'),
              detail: this.candidateSafe().nodes.length.toString() + ' 个',
              showChevron: false,
              onRowClick: (): void => {}
            })
            if ((this.candidateSafe().skipped ?? 0) > 0) {
              SettingRow({
                label: $r('app.string.config_skipped'),
                detail: (this.candidateSafe().skipped ?? 0).toString() + ' 个',
                showChevron: false,
                onRowClick: (): void => {}
              })
            }
            SettingRow({
              label: $r('app.string.config_preview_nodes'),
              detail: '',
              onRowClick: (): void => {
                this.sheets.openNodePreview(this.candidateSafe());
              }
            })

            if (this.error.length > 0) {
              Text(this.error).fontSize(12).fontColor(DANGER).width('100%').lineHeight(20)
            }

            Button({ type: ButtonType.Normal }) {
              if (this.confirming) {
                LoadingProgress().width(22).height(22).color(Color.White)
              } else {
                Text($r('app.string.config_add')).fontSize(15).fontColor(Color.White)
              }
            }
            .width('100%')
            .height(48)
            .borderRadius(14)
            .backgroundColor(PRIMARY)
            .enabled(!this.confirming && this.busy.length === 0)
            .onClick(() => {
              this.confirm();
            })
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
