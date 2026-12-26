import { VpnRuntime } from '../model/VpnRuntime';

interface CountryRequest {
  key: string;
  profileId: string;
  name: string;
  resolve: (code: string) => void;
}

const requests: Map<string, Promise<string>> = new Map();
let pending: CountryRequest[] = [];
let running = false;

async function runPending(runtime: VpnRuntime): Promise<void> {
  while (pending.length > 0) {
    const profileId = pending[0].profileId;
    const batch = pending.filter((item: CountryRequest) => item.profileId === profileId).slice(0, 24);
    pending = pending.filter((item: CountryRequest) => !batch.includes(item));
    let endpoints: Record<string, string> = {};
    let countries: Record<string, string> = {};
    try {
      endpoints = await runtime.readNodeEndpoints(profileId, batch.map((item: CountryRequest) => item.name));
      const addresses: string[] = Array.from(new Set<string>(Object.values(endpoints)));
      countries = await runtime.readEndpointCountries(addresses);
    } catch {
      // Location is optional. A DNS or database failure keeps the neutral icon.
    }
    for (const item of batch) {
      requests.delete(item.key);
      const host = endpoints[item.name];
      const code = typeof host === 'string' ? countries[host] : undefined;
      item.resolve(typeof code === 'string' ? code : '');
    }
  }
  running = false;
}

export function nodeCountry(runtime: VpnRuntime, profileId: string, name: string): Promise<string> {
  if (!profileId || !name) {
    return Promise.resolve('');
  }
  const key = profileId + '\u0000' + name;
  const active = requests.get(key);
  if (active !== undefined) {
    return active;
  }
  const request = new Promise<string>((resolve) => {
    pending.push({ key, profileId, name, resolve });
  });
  requests.set(key, request);
  if (!running) {
    running = true;
    setTimeout(() => { runPending(runtime); }, 45);
  }
  return request;
}

export function countryFlag(code: string): string {
  return /^[A-Z]{2}$/.test(code) ? String.fromCodePoint(0x1F1E6 + code.charCodeAt(0) - 65,
    0x1F1E6 + code.charCodeAt(1) - 65) : '';
}

export function nodeDisplayName(name: string): string {
  const display = name.replace(/^(?:[\uD83C][\uDDE6-\uDDFF][\uD83C][\uDDE6-\uDDFF]\s*)+/, '').trim();
  return display || name;
}
