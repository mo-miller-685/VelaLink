import { BODY_SIZE, INK, LINE, MUTED, PRIMARY, SECTION_TITLE_SIZE, SUPPORT_SIZE } from '../ui/Theme';
import { AppTypography, appTextWeight, DEFAULT_TYPOGRAPHY } from '../model/AppTypography';

@Component
export struct SectionHeading {
  @Prop title: ResourceStr = '';
  @StorageProp('appTypography') private typography: AppTypography = DEFAULT_TYPOGRAPHY;

  build() {
    Text(this.title).fontSize(SECTION_TITLE_SIZE).fontWeight(appTextWeight(this.typography.weight, true)).fontColor(INK)
      .width('100%').margin({ bottom: 6 })
  }
}

@Component
export struct DetailField {
  @Prop label: ResourceStr = '';
  @Prop value: ResourceStr = '—';
  @Prop divider: boolean = true;
  @Prop stacked: boolean = false;
  @StorageProp('appTypography') private typography: AppTypography = DEFAULT_TYPOGRAPHY;

  build() {
    if (this.stacked) {
      Column({ space: 5 }) {
        Text(this.label).fontSize(SUPPORT_SIZE).fontWeight(appTextWeight(this.typography.weight))
          .fontColor(MUTED).width('100%')
        Text(this.value).fontSize(BODY_SIZE).fontWeight(appTextWeight(this.typography.weight)).fontColor(INK).width('100%')
          .wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.LocalDevice)
      }
      .width('100%').padding({ top: 10, bottom: 10 })
      .border({ width: { bottom: this.divider ? 1 : 0 }, color: LINE })
    } else {
      Row({ space: 12 }) {
        Text(this.label).fontSize(BODY_SIZE).fontWeight(appTextWeight(this.typography.weight)).fontColor(INK)
          .layoutWeight(1)
        Text(this.value).fontSize(SUPPORT_SIZE).fontWeight(appTextWeight(this.typography.weight)).fontColor(MUTED)
          .textAlign(TextAlign.End)
          .constraintSize({ maxWidth: '60%' }).wordBreak(WordBreak.BREAK_ALL)
      }
      .width('100%').constraintSize({ minHeight: 46 }).padding({ top: 8, bottom: 8 })
      .border({ width: { bottom: this.divider ? 1 : 0 }, color: LINE })
    }
  }
}

@Component
export struct EmptyState {
  @Prop artwork: Resource = $r('app.media.empty_general');
  @Prop title: ResourceStr = '';
  @Prop detail: ResourceStr = '';
  @Prop action: ResourceStr = '';
  @Prop compact: boolean = false;
  onAction: () => void = (): void => {};
  @StorageProp('emptyStateMotion') private motion: boolean = true;
  @StorageProp('appTypography') private typography: AppTypography = DEFAULT_TYPOGRAPHY;
  @State private revealed: boolean = false;

  private reveal(): void {
    if (!this.motion || this.compact) {
      this.revealed = true;
      return;
    }
    this.getUIContext().animateTo({ duration: 380, curve: Curve.EaseOut }, () => { this.revealed = true; });
  }

  build() {
    Column({ space: 9 }) {
      Image(this.artwork)
        .width(this.compact ? 112 : 182).height(this.compact ? 93 : 146).objectFit(ImageFit.Cover)
        .accessibilityLevel('no')
        .opacity(this.revealed || !this.motion || this.compact ? 1 : 0.35)
        .translate({ y: this.revealed || !this.motion || this.compact ? 0 : 7 })
        .onAppear(() => { this.reveal(); })
      Text(this.title).fontSize(this.compact ? 14 : 19).fontWeight(appTextWeight(this.typography.weight, true))
        .fontColor(INK)
        .textAlign(TextAlign.Center)
      if (this.detail !== '') {
        Text(this.detail).fontSize(SUPPORT_SIZE).fontWeight(appTextWeight(this.typography.weight)).lineHeight(20)
          .fontColor(MUTED).textAlign(TextAlign.Center)
      }
      if (this.action !== '') {
        Button(this.action).constraintSize({ minHeight: 44 }).fontSize(14).fontWeight(FontWeight.Medium)
          .padding({ left: 20, right: 20 }).backgroundColor(PRIMARY).fontColor(Color.White)
          .margin({ top: 4 }).onClick(this.onAction)
      }
    }
    .width('100%').constraintSize({ minHeight: this.compact ? 132 : 246, maxWidth: 440 })
    .padding({ left: 18, right: 18, top: 20, bottom: 20 })
    .justifyContent(FlexAlign.Center)
  }
}
