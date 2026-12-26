import { BODY_SIZE, DANGER, INK, LINE, MUTED, PRIMARY, ROW_HEIGHT, SELECTION_SURFACE, SUPPORT_SIZE } from '../ui/Theme';
import { localizedText } from '../ui/LocalizedText';
import { AppTypography, appTextWeight, DEFAULT_TYPOGRAPHY } from '../model/AppTypography';

@Component
export struct SettingRow {
  @Prop label: ResourceStr = '';
  @Prop detail: ResourceStr = '';
  @Prop symbol: Resource | undefined = undefined;
  @Prop navigation: boolean = false;
  @Prop showDivider: boolean = true;
  @Prop showChevron: boolean = true;
  @Prop danger: boolean = false;
  @Prop selected: boolean = false;
  @StorageProp('appTypography') private typography: AppTypography = DEFAULT_TYPOGRAPHY;
  onRowClick: () => void = (): void => {};

  private accessibleLabel(): string {
    const context = this.getUIContext();
    const label = localizedText(context, this.label);
    const detail = localizedText(context, this.detail);
    return detail ? `${label}, ${detail}` : label;
  }

  build() {
    Row({ space: 12 }) {
      if (this.symbol !== undefined) {
        SymbolGlyph(this.symbol).fontSize(20).fontColor([this.danger ? DANGER : this.selected ? PRIMARY : MUTED])
          .width(22)
      }
      Text(this.label)
        .fontSize(BODY_SIZE)
        .fontColor(this.danger ? DANGER : (this.selected ? PRIMARY : INK))
        .fontWeight(appTextWeight(this.typography.weight, this.selected))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (this.detail !== '') {
        Text(this.detail).fontSize(SUPPORT_SIZE).fontWeight(appTextWeight(this.typography.weight)).fontColor(MUTED)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '60%' })
      }
      if (this.showChevron && !this.danger) {
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(16).fontColor([this.selected ? PRIMARY : MUTED])
      }
    }
    .width('100%')
    .constraintSize({ minHeight: ROW_HEIGHT })
    .padding({ left: this.navigation ? 10 : 0, right: this.navigation ? 10 : 0, top: 7, bottom: 7 })
    .backgroundColor(this.navigation && this.selected ? SELECTION_SURFACE : Color.Transparent)
    .borderRadius(this.navigation ? 12 : 0)
    .border({ width: { bottom: !this.navigation && this.showDivider ? 1 : 0 }, color: LINE })
    .accessibilityGroup(true)
    .accessibilitySelected(this.selected)
    .accessibilityText(this.accessibleLabel())
    .focusable(this.navigation || this.showChevron)
    .onClick(() => {
      this.onRowClick();
    })
  }
}
