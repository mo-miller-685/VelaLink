import { MUTED } from '../ui/Theme';
import { localizedText } from '../ui/LocalizedText';

@Component
export struct TermHelp {
  @Prop title: ResourceStr = '';
  @Prop explanation: ResourceStr = '';
  @State private shown: boolean = false;

  build() {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph($r('sys.symbol.questionmark_circle')).fontSize(18).fontColor([MUTED])
    }
    .width(44).height(44).padding(0).backgroundColor(Color.Transparent)
    .accessibilityText(localizedText(this.getUIContext(), this.title))
    .onClick(() => { this.shown = !this.shown; })
    .bindPopup(this.shown, {
      message: localizedText(this.getUIContext(), this.explanation),
      placement: Placement.Bottom,
      onStateChange: (event: PopupStateChangeParam) => { this.shown = event.isVisible; }
    })
  }
}
