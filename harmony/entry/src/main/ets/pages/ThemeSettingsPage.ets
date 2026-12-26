import { ConfigurationConstant } from '@kit.AbilityKit';
import { saveAppTheme, SYSTEM_THEME } from '../model/AppTheme';
import { AppTypography, appTextWeight, DEFAULT_TYPOGRAPHY, saveTypography } from '../model/AppTypography';
import { SheetController } from '../model/SheetModels';
import { themeScroller } from '../ui/NavigationScrollers';
import { BACKGROUND, BODY_SIZE, INK, LINE, MUTED, PAGE_BOTTOM_INSET, PAGE_PADDING, PAGE_TOP_PADDING,
  PRIMARY, ROW_HEIGHT, SELECTION_SURFACE, SURFACE, SURFACE_2 } from '../ui/Theme';
import { TermHelp } from '../components/TermHelp';
import { localizedText } from '../ui/LocalizedText';
import { appLanguage, DEFAULT_LANGUAGE, setAppLanguage } from '../model/AppLanguage';
import { SectionHeading } from '../components/PagePatterns';

interface ThemeOption {
  mode: ConfigurationConstant.ColorMode;
  label: Resource;
}

const THEME_OPTIONS: ThemeOption[] = [
  { mode: SYSTEM_THEME, label: $r('app.string.theme_system') },
  { mode: ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT, label: $r('app.string.theme_light') },
  { mode: ConfigurationConstant.ColorMode.COLOR_MODE_DARK, label: $r('app.string.theme_dark') }
];

interface LanguageOption { tag: string; label: ResourceStr }

const LANGUAGES: LanguageOption[] = [
  { tag: DEFAULT_LANGUAGE, label: $r('app.string.settings_follow_system') },
  { tag: 'zh-CN', label: '简体中文' },
  { tag: 'en-US', label: 'English' }
];

const FONT_LABELS: Resource[] = [
  $r('app.string.settings_follow_system'), $r('app.string.typography_serif'), $r('app.string.typography_mono')
];
const WEIGHT_LABELS: Resource[] = [
  $r('app.string.typography_regular'), $r('app.string.typography_medium'), $r('app.string.typography_bold')
];

export function themeLabel(mode: ConfigurationConstant.ColorMode): ResourceStr {
  return THEME_OPTIONS.find((option: ThemeOption) => option.mode === mode)?.label ?? THEME_OPTIONS[0].label;
}

@Component
export struct ThemeSettingsPage {
  @Consume('appPageContentWidth') private pageContentWidth: number;
  @Consume('sheetController') sheets: SheetController;
  @StorageProp('appTheme') private theme: ConfigurationConstant.ColorMode = SYSTEM_THEME;
  @StorageLink('emptyStateMotion') private emptyStateMotion: boolean = true;
  @StorageLink('professionalMode') private professional: boolean = true;
  @StorageProp('appLanguage') private language: string = DEFAULT_LANGUAGE;
  @StorageProp('appTypography') @Watch('syncTypography') private typography: AppTypography = DEFAULT_TYPOGRAPHY;
  @State private saving: boolean = false;
  @State private savingTypography: boolean = false;
  @State private contentWidth: number = 0;
  @State private draftSize: number = 100;
  @State private draftWeight: number = 0;

  aboutToAppear(): void {
    AppStorage.setOrCreate('appLanguage', appLanguage());
    this.syncTypography();
  }

  private syncTypography(): void {
    this.draftSize = this.typography.size;
    this.draftWeight = this.typography.weight;
  }

  private async changeTypography(value: AppTypography): Promise<void> {
    const ui = this.getUIContext();
    const context = ui.getHostContext();
    if (this.savingTypography || context === undefined) {
      return;
    }
    this.savingTypography = true;
    try {
      await saveTypography(context, value);
    } catch {
      this.syncTypography();
      this.sheets.openMessage(localizedText(ui, $r('app.string.typography_title')),
        localizedText(ui, $r('app.string.typography_error')));
    } finally {
      this.savingTypography = false;
    }
  }

  private changeLanguage(index: number): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined || LANGUAGES[index] === undefined || LANGUAGES[index].tag === this.language) {
      return;
    }
    try {
      setAppLanguage(context, LANGUAGES[index].tag);
    } catch {
      this.sheets.openMessage(localizedText(this.getUIContext(), $r('app.string.settings_language')),
        localizedText(this.getUIContext(), $r('app.string.settings_language_error')));
    }
  }

  private languageIndex(): number {
    return Math.max(0, LANGUAGES.findIndex((option: LanguageOption) => option.tag === this.language));
  }

  private async select(mode: ConfigurationConstant.ColorMode): Promise<void> {
    const context = this.getUIContext().getHostContext();
    if (this.saving || mode === this.theme || context === undefined) {
      return;
    }
    this.saving = true;
    try {
      await saveAppTheme(context, mode);
    } catch {
      this.sheets.openMessage(localizedText(this.getUIContext(), $r('app.string.title_theme')),
        localizedText(this.getUIContext(), $r('app.string.settings_theme_error')));
    } finally {
      this.saving = false;
    }
  }

  @Builder
  thumbnail(dark: boolean) {
    Column({ space: 4 }) {
      Row().width('44%').height(4).borderRadius(2).backgroundColor(dark ? '#a6afc8' : '#808aa3')
      Row() {
        Row().width('25%').height(3).borderRadius(2).backgroundColor(dark ? '#a6afc8' : '#808aa3')
        Blank()
        Row().width('20%').height(4).borderRadius(2).backgroundColor(dark ? '#a4b8ff' : PRIMARY)
      }
      .width('100%').height(12).padding({ left: 4, right: 4 })
      .borderRadius(3).backgroundColor(dark ? '#303549' : Color.White)
      Row().width('100%').height(9).borderRadius(3).backgroundColor(dark ? '#303549' : Color.White)
    }
    .layoutWeight(1).height(48).padding(6).alignItems(HorizontalAlign.Start)
    .backgroundColor(dark ? '#1c1f2a' : '#edf0f7')
  }

  @Builder
  themeOption(option: ThemeOption, compact: boolean) {
    Button({ type: ButtonType.Normal }) {
      Flex({ direction: compact ? FlexDirection.Row : FlexDirection.Column, alignItems: ItemAlign.Center }) {
        Row() {
          if (option.mode !== ConfigurationConstant.ColorMode.COLOR_MODE_DARK) {
            this.thumbnail(false)
          }
          if (option.mode !== ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT) {
            this.thumbnail(true)
          }
        }
        .width(compact ? 70 : '100%').borderRadius(7).clip(true).accessibilityLevel('no')
        Row({ space: 4 }) {
          Text(option.label).fontSize(13).fontWeight(appTextWeight(this.typography.weight, this.theme === option.mode))
            .fontColor(this.theme === option.mode ? PRIMARY : INK).maxLines(2)
          if (this.theme === option.mode) {
            SymbolGlyph($r('sys.symbol.checkmark')).fontSize(14).fontColor([PRIMARY]).accessibilityLevel('no')
          }
        }
        .padding(compact ? { left: 8 } : { top: 6, bottom: 2 })
      }
      .width('100%')
    }
    .layoutWeight(compact ? 0 : 1).width(compact ? '100%' : undefined).padding(7)
    .borderRadius(13).border({ width: 1, color: this.theme === option.mode ? PRIMARY : LINE })
    .backgroundColor(this.theme === option.mode ? SELECTION_SURFACE : SURFACE)
    .accessibilityText(option.label).accessibilitySelected(this.theme === option.mode)
    .enabled(!this.saving).onClick(() => { this.select(option.mode); })
  }

  @Builder
  typographySection() {
    Column({ space: 2 }) {
      Row() {
        Text($r('app.string.typography_title')).fontSize(16)
          .fontWeight(appTextWeight(this.typography.weight, true)).fontColor(INK).layoutWeight(1)
        Button($r('app.string.typography_reset'), { type: ButtonType.Normal }).fontSize(13)
          .constraintSize({ minHeight: 44 }).backgroundColor(Color.Transparent).fontColor(PRIMARY)
          .enabled(!this.savingTypography && (this.typography.family !== 0 || this.typography.size !== 100 ||
            this.typography.weight !== 0))
          .onClick(() => { this.changeTypography(DEFAULT_TYPOGRAPHY); })
      }
      .width('100%')
      Column() {
        Column({ space: 4 }) {
          Text($r('app.string.status_idle')).fontSize(19 * this.draftSize / this.typography.size)
            .fontWeight(appTextWeight(this.draftWeight, true)).fontColor(INK).width('100%')
          Text($r('app.string.typography_preview')).fontSize(14 * this.draftSize / this.typography.size)
            .fontWeight(appTextWeight(this.draftWeight)).fontColor(MUTED).width('100%')
        }
        .width('100%').padding(12).margin({ top: 10 }).borderRadius(12).backgroundColor(SURFACE_2)
        Row({ space: 8 }) {
          Text($r('app.string.typography_family')).fontSize(BODY_SIZE).fontColor(INK)
            .fontWeight(appTextWeight(this.typography.weight)).layoutWeight(1)
          Select(FONT_LABELS.map((label: Resource): SelectOption => ({ value: label })))
            .selected(this.typography.family).value(FONT_LABELS[this.typography.family])
            .accessibilityText($r('app.string.typography_family')).enabled(!this.savingTypography)
            .onSelect((family: number) => {
              this.changeTypography({ family: family, size: this.typography.size, weight: this.typography.weight });
            })
        }
        .width('100%').constraintSize({ minHeight: ROW_HEIGHT })
        Column() {
          Row() {
            Text($r('app.string.typography_size')).fontSize(BODY_SIZE).fontColor(INK)
              .fontWeight(appTextWeight(this.typography.weight)).layoutWeight(1)
            Text(this.draftSize + '%').fontSize(13).fontColor(MUTED)
          }
          .width('100%')
          Slider({ value: this.draftSize, min: 90, max: 130, step: 10 })
            .width('100%').selectedColor(PRIMARY).enabled(!this.savingTypography)
            .accessibilityText($r('app.string.typography_size'))
            .onChange((size: number, mode: SliderChangeMode) => {
              this.draftSize = size;
              if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                this.changeTypography({ family: this.typography.family, size: size, weight: this.typography.weight });
              }
            })
        }
        .width('100%').padding({ top: 10 }).border({ width: { top: 1 }, color: LINE })
        Column() {
          Row() {
            Text($r('app.string.typography_weight')).fontSize(BODY_SIZE).fontColor(INK)
              .fontWeight(appTextWeight(this.typography.weight)).layoutWeight(1)
            Text(WEIGHT_LABELS[this.draftWeight]).fontSize(13).fontColor(MUTED)
          }
          .width('100%')
          Slider({ value: this.draftWeight, min: 0, max: 2, step: 1 })
            .width('100%').selectedColor(PRIMARY).enabled(!this.savingTypography)
            .accessibilityText($r('app.string.typography_weight'))
            .onChange((weight: number, mode: SliderChangeMode) => {
              this.draftWeight = weight;
              if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                this.changeTypography({ family: this.typography.family, size: this.typography.size, weight: weight });
              }
            })
        }
        .width('100%').padding({ top: 10 }).border({ width: { top: 1 }, color: LINE })
      }
      .width('100%').padding({ left: 14, right: 14, bottom: 4 }).borderRadius(16)
      .border({ width: 1, color: LINE }).backgroundColor(SURFACE)
    }
    .width('100%')
  }

  build() {
    Scroll(themeScroller) {
      Row() {
        Column({ space: 16 }) {
          Column() {
            SectionHeading({ title: $r('app.string.appearance_color_mode') })
            if (this.contentWidth < 318 || (this.contentWidth < 380 && this.typography.size >= 120)) {
              Column({ space: 7 }) {
                ForEach(THEME_OPTIONS, (option: ThemeOption) => {
                  this.themeOption(option, true)
                }, (option: ThemeOption) => option.mode.toString())
              }
              .width('100%')
            } else {
              Row({ space: 8 }) {
                ForEach(THEME_OPTIONS, (option: ThemeOption) => {
                  this.themeOption(option, false)
                }, (option: ThemeOption) => option.mode.toString())
              }
              .width('100%')
            }
          }
          .width('100%').onAreaChange((_oldArea: Area, area: Area) => { this.contentWidth = Number(area.width); })
          this.typographySection()
          Column() {
            SectionHeading({ title: $r('app.string.appearance_motion') })
            Row({ space: 12 }) {
              Text($r('app.string.appearance_empty_motion')).fontSize(BODY_SIZE).fontColor(INK)
                .fontWeight(appTextWeight(this.typography.weight)).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.emptyStateMotion }).selectedColor(PRIMARY)
                .accessibilityText($r('app.string.appearance_empty_motion'))
                .onChange((enabled: boolean) => { this.emptyStateMotion = enabled; })
            }
            .width('100%').constraintSize({ minHeight: ROW_HEIGHT }).padding({ left: 14, right: 14 })
            .borderRadius(16).border({ width: 1, color: LINE }).backgroundColor(SURFACE)
          }
          .width('100%')
          Column() {
            Row({ space: 8 }) {
              Text($r('app.string.settings_language')).fontSize(BODY_SIZE).fontColor(INK).layoutWeight(1)
              Select(LANGUAGES.map((option: LanguageOption): SelectOption => ({ value: option.label })))
                .selected(this.languageIndex()).value(LANGUAGES[this.languageIndex()].label)
                .accessibilityText($r('app.string.settings_language'))
                .onSelect((index: number) => { this.changeLanguage(index); })
            }
            .width('100%').constraintSize({ minHeight: ROW_HEIGHT }).border({ width: { bottom: 1 }, color: LINE })
            Row() {
              Text($r('app.string.appearance_interface_mode')).fontSize(BODY_SIZE).fontColor(INK).layoutWeight(1)
              TermHelp({ title: $r('app.string.appearance_interface_mode'), explanation: $r('app.string.appearance_mode_help') })
            }
            .width('100%')
            Row({ space: 8 }) {
              Button($r('app.string.appearance_simple')).layoutWeight(1).height(44)
                .backgroundColor(!this.professional ? SELECTION_SURFACE : SURFACE_2)
                .fontColor(!this.professional ? PRIMARY : INK).accessibilitySelected(!this.professional)
                .onClick(() => { this.professional = false; })
              Button($r('app.string.appearance_professional')).layoutWeight(1).height(44)
                .backgroundColor(this.professional ? SELECTION_SURFACE : SURFACE_2)
                .fontColor(this.professional ? PRIMARY : INK).accessibilitySelected(this.professional)
                .onClick(() => { this.professional = true; })
            }
            .width('100%').padding({ bottom: 12 })
          }
          .width('100%').padding({ left: 14, right: 14, bottom: 3 })
          .borderRadius(16).border({ width: 1, color: LINE }).backgroundColor(SURFACE)
        }
        .width('100%').constraintSize({ maxWidth: Math.min(this.pageContentWidth, 620) })
        .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: PAGE_TOP_PADDING, bottom: PAGE_BOTTOM_INSET })
      }
      .width('100%').justifyContent(FlexAlign.Center)
    }
    .width('100%').height('100%').align(Alignment.Top).backgroundColor(BACKGROUND)
  }
}
