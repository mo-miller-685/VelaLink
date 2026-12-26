import { common } from '@kit.AbilityKit';
import { i18n } from '@kit.LocalizationKit';

export const DEFAULT_LANGUAGE = 'default';

export function appLanguage(): string {
  const language = i18n.System.getAppPreferredLanguage().toLowerCase();
  if (language.startsWith('en')) {
    return 'en-US';
  }
  if (language.startsWith('zh')) {
    return 'zh-CN';
  }
  return DEFAULT_LANGUAGE;
}

export function setAppLanguage(context: common.Context, language: string): void {
  i18n.System.setAppPreferredLanguage(language);
  AppStorage.setOrCreate('appLanguage', language);
  context.getApplicationContext().setLanguage(language === DEFAULT_LANGUAGE ?
    i18n.System.getFirstPreferredLanguage() : language);
}
