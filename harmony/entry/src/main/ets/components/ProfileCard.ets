import { ProfileInfo } from '../vpn/VpnFiles';
import { CARD_RADIUS, PRIMARY } from '../ui/Theme';
import { formatBytes, formatDay, paletteColor, selectedNode } from '../ui/Format';
import { VpnRuntime } from '../model/VpnRuntime';
import { countryFlag, nodeCountry, nodeDisplayName } from '../services/NodeCountries';
import { ProfileArtView } from './ProfileArt';

export const WALLET_CARD_HEIGHT: number = 96;
export const WALLET_CARD_STEP: number = 76;

const FULL_CARD_HEIGHT = 144;
const SUPPORT_COLOR = '#E0E7F9';

function emptyProfile(): ProfileInfo {
  return { id: '', title: '', nodes: [], selected: 0 };
}

@Component
export struct NodeChip {
  @Prop @Watch('nodeChanged') name: string = '';
  @Prop @Watch('nodeChanged') profileId: string = '';
  @Prop tone: string = PRIMARY;
  @Prop chipSize: number = 22;
  @Consume('vpnRuntime') runtime: VpnRuntime;
  @State private flag: string = '';
  private visible: boolean = false;
  private request: number = 0;

  private nodeChanged(): void {
    this.flag = '';
    this.loadFlag();
  }

  private loadFlag(): void {
    const request = ++this.request;
    if (!this.visible) {
      return;
    }
    nodeCountry(this.runtime, this.profileId, this.name).then((code: string) => {
      if (request === this.request && this.visible) {
        this.flag = countryFlag(code);
      }
    });
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.request++;
  }

  build() {
    Stack() {
      if (this.flag) {
        Text(this.flag).fontSize(this.chipSize * 0.64)
      } else {
        SymbolGlyph($r('sys.symbol.link')).fontSize(this.chipSize * 0.56).fontColor([this.tone])
      }
    }
    .width(this.chipSize).height(this.chipSize).accessibilityLevel('no')
    .onVisibleAreaChange([0.1], (visible: boolean) => {
      if (visible && !this.visible) {
        this.visible = true;
        this.loadFlag();
      } else if (!visible) {
        this.visible = false;
      }
    })
  }
}

@Component
export struct ProfileCard {
  @Prop profile: ProfileInfo = emptyProfile();
  @Prop seed: number = 0;
  @Prop front: boolean = false;
  @Prop preview: boolean = false;
  @Prop peek: boolean = false;
  @Prop highlighted: boolean = false;
  onOpen: (profile: ProfileInfo) => void = (_profile: ProfileInfo): void => {};

  private cardHeight(): number {
    return this.peek ? WALLET_CARD_HEIGHT : FULL_CARD_HEIGHT;
  }

  private sourceText(): ResourceStr {
    if (this.profile.source === '订阅') {
      return $r('app.string.app_profile_source_subscription');
    }
    if (this.profile.source === '本地' || this.profile.source === '文件' || this.profile.source === '文本') {
      return $r('app.string.app_profile_source_local');
    }
    return this.profile.source ?? '';
  }

  private amount(value?: number): number | undefined {
    return value !== undefined && Number.isFinite(value) && value >= 0 ? value : undefined;
  }

  private tone(): string {
    return paletteColor(this.seed);
  }

  private usagePercent(): number | undefined {
    const total = this.amount(this.profile.quota) ?? 0;
    const used = this.amount(this.profile.used);
    return total > 0 && used !== undefined ? Math.round(used / total * 100) : undefined;
  }

  private usageText(): ResourceStr {
    const total = this.amount(this.profile.quota) ?? 0;
    const used = this.amount(this.profile.used);
    if (total > 0 && used !== undefined) {
      return formatBytes(used) + ' / ' + formatBytes(total);
    }
    if (total > 0) {
      return $r('app.string.config_card_total_quota', formatBytes(total));
    }
    return used !== undefined ? $r('app.string.config_card_used_quota', formatBytes(used)) :
      $r('app.string.config_card_quota_unavailable');
  }

  private dateText(value?: number): string {
    if (value === undefined || !Number.isFinite(value) || value <= 0 || value > 8640000000000000) {
      return '—';
    }
    return formatDay(value);
  }

  private ringAccessibility(): Resource {
    const percent = this.usagePercent();
    return percent === undefined ? $r('app.string.config_card_quota_unavailable') :
      $r('app.string.config_card_quota_percent', percent.toString());
  }

  @Builder
  quotaRing(size: number) {
    Stack() {
      Progress({ value: Math.min(100, this.usagePercent() ?? 0), total: 100, type: ProgressType.Ring })
        .width(size).height(size).style({ strokeWidth: 3, enableSmoothEffect: false })
        .color('#E0ECFF').backgroundColor('#37FFFFFF')
      Text(this.usagePercent() === undefined ? '—' : this.usagePercent() + '%').fontSize(size >= 44 ? 12 : 10)
        .fontWeight(FontWeight.Medium).fontColor(Color.White)
    }
    .width(size).height(size).accessibilityGroup(true)
    .accessibilityText(this.ringAccessibility())
  }

  @Builder
  titleRow() {
    Row({ space: 8 }) {
      Text(this.profile.title)
        .fontSize(this.peek ? 15 : 19).fontWeight(FontWeight.Medium).fontColor(Color.White)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      if (!this.preview && this.front) {
        Text($r('app.string.status_active')).fontSize(11).fontColor(SUPPORT_COLOR).maxLines(1)
      } else if (this.highlighted) {
        SymbolGlyph($r('sys.symbol.checkmark')).fontSize(14).fontColor([Color.White]).accessibilityLevel('no')
      }
    }
    .width('100%').alignItems(VerticalAlign.Center)
  }

  @Builder
  walletContent() {
    Row({ space: 10 }) {
      Column({ space: 3 }) {
        this.titleRow()
        Text($r('app.string.config_card_refreshed', this.dateText(this.profile.updatedAt)))
          .fontSize(11).fontColor(SUPPORT_COLOR).width('100%')
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.dateText(this.profile.expires) !== '—') {
          Text($r('app.string.config_card_valid_until', this.dateText(this.profile.expires)))
            .fontSize(11).fontColor(SUPPORT_COLOR).width('100%')
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .layoutWeight(1).alignItems(HorizontalAlign.Start)
      this.quotaRing(36)
    }
    .width('100%').padding({ left: 14, right: 14, top: 11 }).alignItems(VerticalAlign.Top)
  }

  @Builder
  metricsContent() {
    Column() {
      this.titleRow()

      Row({ space: 10 }) {
        Column({ space: 4 }) {
          Text(nodeDisplayName(selectedNode(this.profile)) || this.sourceText()).fontSize(12).fontColor(SUPPORT_COLOR)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          Text(this.usageText()).fontSize(14).fontWeight(FontWeight.Medium).fontColor(Color.White).width('100%')
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1).alignItems(HorizontalAlign.Start)
        this.quotaRing(44)
      }
      .width('100%')

      Row({ space: 10 }) {
        Text($r('app.string.config_card_refreshed', this.dateText(this.profile.updatedAt)))
          .fontSize(11).fontColor(SUPPORT_COLOR).layoutWeight(1)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text($r('app.string.config_card_valid_until', this.dateText(this.profile.expires)))
          .fontSize(11).fontColor(SUPPORT_COLOR).layoutWeight(1).textAlign(TextAlign.End)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%').alignItems(VerticalAlign.Top)
    }
    .width('100%').height('100%').padding(14).justifyContent(FlexAlign.SpaceBetween)
  }

  @Builder
  cardContent() {
    Stack({ alignContent: Alignment.TopStart }) {
      ProfileArtView({ seed: this.seed, compact: this.peek })
      if (this.peek) {
        this.walletContent()
      } else {
        this.metricsContent()
      }
    }
    .width('100%').height(this.cardHeight()).clip(true).borderRadius(CARD_RADIUS)
    .border({ width: this.highlighted ? 2 : 1, color: this.highlighted ? '#DFEAFF' : '#36FFFFFF' })
    .backgroundColor(this.tone())
  }

  build() {
    if (this.preview) {
      this.cardContent()
    } else {
      Button({ type: ButtonType.Normal, stateEffect: true }) {
        this.cardContent()
      }
      .width('100%').height(this.cardHeight()).padding(0)
      .backgroundColor(this.tone()).borderRadius(CARD_RADIUS)
      .accessibilitySelected(this.highlighted)
      .onClick(() => { this.onOpen(this.profile); })
    }
  }
}
