import { common } from '@kit.AbilityKit';
import { agreementContent } from './AgreementContent';
import { BACKGROUND, BODY_SIZE, INK, MUTED, PAGE_PADDING, PHASE_FAILED, PRIMARY, SHORT_WINDOW_HEIGHT,
  SIDE_NAV_MIN_WIDTH, SURFACE, SURFACE_2 } from '../ui/Theme';

@Component
export struct AgreementGate {
  onAccept: () => Promise<void> = async (): Promise<void> => {};
  @State private agreementVisible: boolean = false;
  @State private centered: boolean = false;
  @State private confirmed: boolean = false;
  @State private busy: boolean = false;
  @State private error: ResourceStr = '';
  private shownOnEntry: boolean = false;

  private showAgreement(): void {
    this.confirmed = false;
    this.error = '';
    this.agreementVisible = true;
  }

  private async agree(): Promise<void> {
    if (this.busy || !this.confirmed) {
      return;
    }
    this.busy = true;
    this.error = '';
    try {
      await this.onAccept();
    } catch {
      this.error = $r('app.string.agreement_save_error');
    } finally {
      this.busy = false;
    }
  }

  private async exit(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
      if (context === undefined) {
        throw new Error('Missing UI ability');
      }
      await context.terminateSelf();
    } catch {
      this.error = $r('app.string.agreement_exit_error');
    } finally {
      this.busy = false;
    }
  }

  @Builder
  agreementSheet() {
    Scroll() {
      Column({ space: 16 }) {
        agreementContent()
        Row({ space: 8 }) {
          Checkbox({ name: 'userAgreement' }).select(this.confirmed).selectedColor(PRIMARY)
            .enabled(!this.busy).accessibilityText($r('app.string.agreement_confirm'))
            .onChange((checked: boolean) => { this.confirmed = checked; })
          Text($r('app.string.agreement_confirm')).fontSize(BODY_SIZE).fontColor(INK).layoutWeight(1)
            .accessibilityLevel('no').onClick(() => {
              if (!this.busy) {
                this.confirmed = !this.confirmed;
              }
            })
        }
        .width('100%').constraintSize({ minHeight: 48 })
        if (this.error !== '') {
          Text(this.error).fontSize(BODY_SIZE).fontColor(PHASE_FAILED).width('100%')
        }
        Column({ space: 8 }) {
          Button($r('app.string.agreement_continue'), { type: ButtonType.Normal }).width('100%')
            .constraintSize({ minHeight: 48 }).borderRadius(14).backgroundColor(PRIMARY).fontColor(Color.White)
            .enabled(this.confirmed && !this.busy).onClick(() => { this.agree(); })
          Button($r('app.string.agreement_decline'), { type: ButtonType.Normal }).width('100%')
            .constraintSize({ minHeight: 48 }).borderRadius(14).backgroundColor(SURFACE_2).fontColor(INK)
            .enabled(!this.busy).onClick(() => { this.exit(); })
        }
        .width('100%')
      }
      .width('100%').padding({ left: PAGE_PADDING, right: PAGE_PADDING, bottom: PAGE_PADDING, top: 8 })
    }
    .id('agreement-sheet-scroll').width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Auto)
    .nestedScroll({ scrollForward: NestedScrollMode.SELF_ONLY, scrollBackward: NestedScrollMode.SELF_ONLY })
  }

  @Builder
  gateContent() {
    Scroll() {
      Column({ space: 15 }) {
        Image($r('app.media.app_icon')).width(64).height(64).borderRadius(16).accessibilityLevel('no')
        Text('VelaLink').fontSize(24).fontWeight(FontWeight.Medium).fontColor(INK)
        Text($r('app.string.agreement_intro')).fontSize(BODY_SIZE).fontColor(MUTED).textAlign(TextAlign.Center)
        Button($r('app.string.agreement_read'), { type: ButtonType.Normal }).width('100%')
          .constraintSize({ minHeight: 48 }).borderRadius(14).backgroundColor(PRIMARY).fontColor(Color.White)
          .enabled(!this.busy).onClick(() => { this.showAgreement(); })
        Button($r('app.string.agreement_decline'), { type: ButtonType.Normal }).width('100%')
          .constraintSize({ minHeight: 48 }).borderRadius(14).backgroundColor(SURFACE_2).fontColor(INK)
          .enabled(!this.busy).onClick(() => { this.exit(); })
        if (!this.agreementVisible && this.error !== '') {
          Text(this.error).fontSize(BODY_SIZE).fontColor(PHASE_FAILED)
        }
      }
      .width('100%').constraintSize({ maxWidth: 440 }).padding(PAGE_PADDING)
    }
    .width('100%').height('100%').align(Alignment.Center).backgroundColor(BACKGROUND)
  }

  build() {
    Stack() {
      this.gateContent()
    }
    .width('100%').height('100%')
    .onSizeChange((_oldSize: SizeOptions, size: SizeOptions) => {
      this.centered = Number(size.width) >= SIDE_NAV_MIN_WIDTH && Number(size.height) >= SHORT_WINDOW_HEIGHT;
      if (!this.shownOnEntry && Number(size.width) > 0 && Number(size.height) > 0) {
        this.shownOnEntry = true;
        this.showAgreement();
      }
    })
    .bindSheet($$this.agreementVisible, this.agreementSheet(), {
      title: { title: $r('app.string.agreement_title') },
      height: SheetSize.LARGE,
      preferType: this.centered ? SheetType.CENTER : SheetType.BOTTOM,
      showClose: true,
      dragBar: false,
      backgroundColor: SURFACE,
      blurStyle: BlurStyle.NONE,
      maskColor: '#16162255',
      onWillDismiss: (action: DismissSheetAction) => {
        if (!this.busy) {
          action.dismiss();
        }
      }
    })
  }
}
