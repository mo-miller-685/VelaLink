import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

export interface AppTypography {
  family: number;
  size: number;
  weight: number;
}

export const DEFAULT_TYPOGRAPHY: AppTypography = { family: 0, size: 100, weight: 0 };
const FONT_FAMILIES: string[] = ['null', 'serif', 'monospace'];
const TYPOGRAPHY_KEY = 'typography';

export function readTypography(context: common.Context): AppTypography {
  try {
    const store = preferences.getPreferencesSync(context, { name: 'appearance' });
    const saved = JSON.parse(store.getSync(TYPOGRAPHY_KEY, '{}') as string) as AppTypography;
    return {
      family: Number.isInteger(saved.family) && FONT_FAMILIES[saved.family] !== undefined ? saved.family : 0,
      size: [90, 100, 110, 120, 130].includes(saved.size) ? saved.size : 100,
      weight: [0, 1, 2].includes(saved.weight) ? saved.weight : 0
    };
  } catch {
    return DEFAULT_TYPOGRAPHY;
  }
}

export function applyTypography(context: common.Context, value: AppTypography): void {
  const app = context.getApplicationContext();
  app.setFont(FONT_FAMILIES[value.family]);
  app.setFontSizeScale(value.size / 100);
  AppStorage.setOrCreate('appTypography', value);
}

export async function saveTypography(context: common.Context, value: AppTypography): Promise<void> {
  const store = preferences.getPreferencesSync(context, { name: 'appearance' });
  const previous = AppStorage.get<AppTypography>('appTypography') ?? DEFAULT_TYPOGRAPHY;
  try {
    applyTypography(context, value);
    store.putSync(TYPOGRAPHY_KEY, JSON.stringify(value));
    await store.flush();
  } catch {
    store.putSync(TYPOGRAPHY_KEY, JSON.stringify(previous));
    applyTypography(context, previous);
    throw new Error('Could not save typography');
  }
}

export function appTextWeight(weight: number, heading: boolean = false): FontWeight {
  if (heading) {
    return weight === 0 ? FontWeight.Medium : weight === 1 ? FontWeight.Bold : FontWeight.Bolder;
  }
  return weight === 0 ? FontWeight.Regular : weight === 1 ? FontWeight.Medium : FontWeight.Bold;
}
