import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';

// Increase this version when the agreement changes and requires renewed confirmation.
export const AGREEMENT_VERSION: number = 3;
const ACCEPTED_VERSION = 'acceptedVersion';

export function hasAcceptedAgreement(context: common.Context): boolean {
  try {
    const store = preferences.getPreferencesSync(context, { name: 'userAgreement' });
    return store.getSync(ACCEPTED_VERSION, 0) === AGREEMENT_VERSION;
  } catch {
    hilog.warn(0x1111, 'VelaLink', 'Could not read agreement version');
    return false;
  }
}

export async function acceptAgreement(context: common.Context): Promise<void> {
  const store = preferences.getPreferencesSync(context, { name: 'userAgreement' });
  const previous = store.getSync(ACCEPTED_VERSION, 0);
  try {
    store.putSync(ACCEPTED_VERSION, AGREEMENT_VERSION);
    await store.flush();
  } catch {
    store.putSync(ACCEPTED_VERSION, previous);
    throw new Error('Could not save agreement version');
  }
}
