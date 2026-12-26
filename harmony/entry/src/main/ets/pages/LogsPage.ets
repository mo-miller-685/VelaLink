import { common } from '@kit.AbilityKit';
import { SheetController } from '../model/SheetModels';
import { VpnRuntime } from '../model/VpnRuntime';
import { PlatformServices } from '../services/PlatformServices';
import { logsScroller } from '../ui/NavigationScrollers';
import { EmptyState } from '../components/PagePatterns';
import { groupRunLogs, RunLogGroup, runLogText } from '../model/RunLogGroups';
import { localizedText } from '../ui/LocalizedText';
import {
  BACKGROUND,
  INK,
  LINE,
  MUTED,
  PAGE_BOTTOM_INSET,
  PAGE_MAX_WIDTH,
  PAGE_PADDING,
  PAGE_TOP_PADDING,
  PRIMARY,
  SURFACE_2,
  TWO_COLUMN_MIN_WIDTH,
  WIDE_TEXT_MAX_WIDTH
} from '../ui/Theme';

const MAX_LINES = 12000;
const PAGE_LINES = 100;
const LEVELS: string[] = ['', 'INFO', 'WARNING', 'ERROR', 'DEBUG', 'DNS'];
const LOG_GROUP_OPTIONS: SelectOption[] = [
  { value: $r('app.string.logs_by_session') }, { value: $r('app.string.logs_by_day') },
  { value: $r('app.string.logs_by_month') }, { value: $r('app.string.logs_by_year') }
];

@Component
export struct LogsPage {
  @Prop @Watch('updatePolling') active: boolean = false;
  @Consume('appForeground') @Watch('updatePolling') foreground: boolean;
  @Consume('vpnRuntime') runtime: VpnRuntime;
  @Consume('sheetController') sheets: SheetController;
  @Consume('appWindowWidth') private windowWidth: number;
  private lines: string[] = [];
  private logOffset: number = 0;
  private loading: boolean = false;
  @State private initialLoad: boolean = true;
  @State private loadFailed: boolean = false;
  @State private level: number = 0;
  @State private grouping: number = 0;
  @State private groups: RunLogGroup[] = [];
  @State private expanded: string = '@latest';
  @State private limit: number = PAGE_LINES;
  private timer: number = -1;
  private mounted: boolean = false;

  aboutToAppear(): void {
    this.mounted = true;
    this.updatePolling();
  }

  aboutToDisappear(): void {
    this.mounted = false;
    this.updatePolling();
  }

  private updatePolling(): void {
    const visible = this.mounted && this.active && this.foreground;
    if (visible && this.timer < 0) {
      this.load(this.initialLoad);
      this.timer = setInterval(() => { this.load(false); }, 1000);
    } else if (!visible && this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  private async load(reset: boolean): Promise<void> {
    if (this.loading) {
      return;
    }
    this.loading = true;
    try {
      const data = await this.runtime.readLogs(reset ? 0 : this.logOffset);
      if ((data.error ?? '').length > 0) {
        this.loadFailed = true;
        return;
      }
      this.loadFailed = false;
      const incoming = data.lines ?? [];
      if (reset || data.reset) {
        this.lines = incoming;
      } else if (incoming.length > 0) {
        this.lines = this.lines.concat(incoming);
      }
      if (this.lines.length > MAX_LINES) {
        this.lines = this.lines.slice(this.lines.length - MAX_LINES);
      }
      this.logOffset = data.next ?? 0;
      if (reset || data.reset || incoming.length > 0) {
        this.refreshGroups();
      }
    } catch {
      this.loadFailed = true;
    } finally {
      this.loading = false;
      this.initialLoad = false;
    }
  }

  private refreshGroups(): void {
    this.groups = groupRunLogs(this.lines, this.grouping, LEVELS[this.level]);
  }

  private resetSelection(): void {
    this.expanded = '@latest';
    this.limit = PAGE_LINES;
    this.refreshGroups();
  }

  private visibleGroup(): string {
    return this.expanded === '@latest' ? this.groups[0]?.key ?? '@closed' : this.expanded;
  }

  private groupTitle(key: string): ResourceStr {
    if (!key) {
      return $r('app.string.logs_undated');
    }
    if (key.startsWith('session:')) {
      return new Date(Number(key.slice('session:'.length))).toLocaleString();
    }
    return key;
  }

  private async clear(): Promise<void> {
    if (this.loading) {
      return;
    }
    this.loading = true;
    try {
      const error = await this.runtime.clearLogs();
      if (!error) {
        this.lines = [];
        this.logOffset = 0;
        this.resetSelection();
      }
      const ui = this.getUIContext();
      this.sheets.openMessage(localizedText(ui, $r('app.string.title_logs')),
        error || localizedText(ui, $r('app.string.logs_cleared')));
    } finally {
      this.loading = false;
    }
  }

  private confirmClear(): void {
    this.getUIContext().getPromptAction().showDialog({
      title: $r('app.string.action_clear'), message: $r('app.string.logs_clear_all_hint'),
      buttons: [{ text: $r('app.string.action_cancel'), color: $r('app.color.ink') },
        { text: $r('app.string.action_clear'), color: $r('app.color.danger') }]
    }).then((result) => {
      if (result.index === 1) {
        this.clear();
      }
    }).catch(() => {});
  }

  private share(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (context === undefined) {
      return;
    }
    const group = this.groups.find((entry: RunLogGroup) => entry.key === this.visibleGroup()) ?? this.groups[0];
    if (group === undefined) {
      return;
    }
    const text = group.lines.slice(0, 200).reverse().join('\n');
    const title = localizedText(this.getUIContext(), $r('app.string.title_logs'));
    PlatformServices.share(context, 'VelaLink · ' + title, text).then((error: string) => {
      if (error.length > 0) {
        this.sheets.openMessage('分享', error);
      }
    });
  }

  build() {
    Scroll(logsScroller) {
      Row() {
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Select(LOG_GROUP_OPTIONS).selected(this.grouping).value(LOG_GROUP_OPTIONS[this.grouping].value)
              .onSelect((index: number) => { this.grouping = index; this.resetSelection(); })
            Select(LEVELS.map((level: string): SelectOption => ({ value: level || $r('app.string.logs_all_levels') })))
              .selected(this.level).value(LEVELS[this.level] || $r('app.string.logs_all_levels'))
              .onSelect((index: number) => { this.level = index; this.resetSelection(); })
          }
          .width('100%')
          Row({ space: 8 }) {
            Blank()
            Button($r('app.string.action_clear'))
              .height(36)
              .fontSize(13)
              .fontColor(MUTED)
              .backgroundColor(Color.Transparent)
              .onClick(() => {
                this.confirmClear();
              })
            Button($r('app.string.action_share'))
              .height(36)
              .fontSize(13)
              .fontColor(PRIMARY)
              .backgroundColor(Color.Transparent)
              .enabled(this.groups.length > 0)
              .onClick(() => {
                this.share();
              })
          }
          .width('100%')

          if (this.initialLoad) {
            LoadingProgress().width(28).height(28).color(PRIMARY)
              .accessibilityText($r('app.string.logs_loading')).margin({ top: 12 })
          } else if (this.groups.length === 0 && this.loadFailed && this.level === 0) {
            EmptyState({ artwork: $r('app.media.empty_error'), title: $r('app.string.logs_load_failed'),
              action: $r('app.string.action_retry'), onAction: () => { this.load(true); } })
          } else if (this.groups.length === 0) {
            EmptyState({ title: $r('app.string.logs_empty'),
              action: this.level > 0 ? $r('app.string.action_clear_filters') : '',
              onAction: () => { this.level = 0; this.resetSelection(); } })
          } else {
            if (this.loadFailed) {
              Text($r('app.string.logs_load_failed')).fontSize(13).fontColor(MUTED).width('100%')
            }
            ForEach(this.groups, (group: RunLogGroup) => {
              Column() {
                Button({ type: ButtonType.Normal }) {
                  Row({ space: 8 }) {
                    Text(this.groupTitle(group.key)).fontSize(14).fontWeight(FontWeight.Medium).fontColor(INK).layoutWeight(1)
                    Text(String(group.lines.length)).fontSize(12).fontColor(MUTED)
                    SymbolGlyph(this.visibleGroup() === group.key ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
                      .fontSize(14).fontColor([MUTED])
                  }
                  .width('100%').padding({ left: 12, right: 12 })
                }
                .width('100%').height(48).padding(0).backgroundColor(Color.Transparent)
                .accessibilitySelected(this.visibleGroup() === group.key)
                .onClick(() => {
                  this.expanded = this.visibleGroup() === group.key ? '@closed' : group.key;
                  this.limit = PAGE_LINES;
                })
                if (this.visibleGroup() === group.key) {
                  Column() {
                    ForEach(group.lines.slice(0, this.limit), (line: string) => {
                      Text(runLogText(line, this.grouping)).fontSize(12).fontColor(INK).width('100%')
                        .padding({ top: 5, bottom: 5 }).border({ width: { bottom: 1 }, color: LINE })
                    }, (line: string, index: number) => index + ':' + line)
                    if (group.lines.length > this.limit) {
                      Button($r('app.string.logs_more')).height(44).backgroundColor(Color.Transparent).fontColor(PRIMARY)
                        .onClick(() => { this.limit += PAGE_LINES; })
                    }
                  }
                  .width('100%').padding({ left: 12, right: 12 })
                }
              }
              .width('100%').backgroundColor(SURFACE_2).borderRadius(14)
            }, (group: RunLogGroup) => group.key + ':' + group.lines.length + ':' + group.lines[0])
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: this.windowWidth >= TWO_COLUMN_MIN_WIDTH ? WIDE_TEXT_MAX_WIDTH : PAGE_MAX_WIDTH })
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
    .scrollBar(this.windowWidth >= TWO_COLUMN_MIN_WIDTH ? BarState.Auto : BarState.Off)
  }
}
