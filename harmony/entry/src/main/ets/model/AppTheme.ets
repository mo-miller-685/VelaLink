import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';

export const SYSTEM_THEME = ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
const THEME_KEY: string = 'colorMode';

function themePreferences(context: common.Context): preferences.Preferences {
  return preferences.getPreferencesSync(context, { name: 'appearance' });
}

export function readAppTheme(context: common.Context): ConfigurationConstant.ColorMode {
  try {
    const saved = themePreferences(context).getSync(THEME_KEY, SYSTEM_THEME);
    if (saved === ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT ||
      saved === ConfigurationConstant.ColorMode.COLOR_MODE_DARK) {
      return saved;
    }
  } catch {
    hilog.warn(0x1111, 'VelaLink', 'Could not read the app theme');
  }
  return SYSTEM_THEME;
}

export function applyAppTheme(context: common.Context, mode: ConfigurationConstant.ColorMode): void {
  context.getApplicationContext().setColorMode(mode);
  AppStorage.setOrCreate('appTheme', mode);
}

export async function saveAppTheme(context: common.Context, mode: ConfigurationConstant.ColorMode): Promise<void> {
  const store = themePreferences(context);
  const previous = AppStorage.get<ConfigurationConstant.ColorMode>('appTheme') ?? SYSTEM_THEME;
  applyAppTheme(context, mode);
  try {
    store.putSync(THEME_KEY, mode);
    await store.flush();
  } catch {
    applyAppTheme(context, previous);
    store.putSync(THEME_KEY, previous);
    throw new Error('Could not save the app theme');
  }
}
