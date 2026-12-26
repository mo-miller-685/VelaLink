import { INK, LINE, MUTED, PRIMARY, SURFACE_2 } from '../ui/Theme';
import { NodeChip } from './ProfileCard';
import { nodeDisplayName } from '../services/NodeCountries';

@Component
export struct NodeRow {
  @Prop name: string = '';
  @Prop profileId: string = '';
  @Prop latencyText: string = '—';
  @Prop selected: boolean = false;
  @Prop selectedText: string = '当前节点';
  @Prop actionText: string = '选择节点';
  @Prop canSelect: boolean = true;
  @Prop tone: string = PRIMARY;
  @Prop showProbe: boolean = true;
  @Prop protocol: string = '';
  @Prop compact: boolean = false;
  @Prop inspected: boolean = false;
  onSelect: () => void = (): void => {};
  onProbe: () => void = (): void => {};

  build() {
    Row({ space: 10 }) {
      NodeChip({ name: this.name, profileId: this.profileId, tone: this.tone, chipSize: 30 })
      Button({ type: ButtonType.Normal }) {
        Column({ space: 3 }) {
          Text(nodeDisplayName(this.name))
            .fontSize(14)
            .fontColor(INK)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (!this.compact || this.selected) {
            Text(this.selected ? this.selectedText : this.actionText)
              .fontSize(12)
              .fontColor(this.selected ? PRIMARY : MUTED)
          }
        }
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .height(this.compact ? 48 : 60)
      .padding(0)
      .backgroundColor(Color.Transparent)
      .enabled(this.canSelect)
      .onClick(() => {
        this.onSelect();
      })

      if (this.compact && this.protocol) {
        Text(this.protocol).fontSize(11).fontColor(MUTED).width(64)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      if (this.showProbe) {
        Button({ type: ButtonType.Normal }) {
          if (this.latencyText === '—') {
            SymbolGlyph($r('sys.symbol.performance')).fontSize(19).fontColor([PRIMARY])
          } else {
            Text(this.latencyText).fontSize(13).fontColor(PRIMARY)
          }
        }
        .height(44).constraintSize({ minWidth: 44, maxWidth: this.compact ? 96 : 160 })
        .padding({ left: 6, right: 6 })
          .backgroundColor(Color.Transparent)
          .accessibilityText('测速，' + this.name + (this.latencyText === '—' ? '' : '，' + this.latencyText))
          .onClick(() => {
            this.onProbe();
          })
      }

      if (this.selected) {
        SymbolGlyph($r('sys.symbol.checkmark')).fontSize(16).fontColor([PRIMARY])
      }
    }
    .width('100%')
    .height(this.compact ? 48 : 60)
    .backgroundColor(this.inspected ? SURFACE_2 : Color.Transparent)
    .border({ width: { bottom: 1 }, color: LINE })
  }
}
