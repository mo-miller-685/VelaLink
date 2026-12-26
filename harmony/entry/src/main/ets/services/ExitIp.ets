import { http } from '@kit.NetworkKit';

interface IpLocation {
  country?: string;
  region?: string;
  city?: string;
}

interface IpProvider {
  asn?: string;
  isp?: string;
  org?: string;
}

interface IpQueryResponse {
  ip?: string;
  location?: IpLocation;
  isp?: IpProvider;
  risk?: IpQueryNetwork;
}

interface IpQueryNetwork {
  is_datacenter?: boolean;
  is_mobile?: boolean;
}

interface IpRiskResponse {
  risk?: IpRisk;
  network?: IpNetwork;
  evidence_state?: string;
  degraded?: boolean;
}

interface IpRisk {
  score?: number;
  signals?: string[];
}

interface IpNetwork {
  usage_type?: string;
}

export interface ExitAddress {
  address: string;
  location: string;
  provider: string;
  networkType: string;
}

export interface ExitRisk {
  networkType: string;
  score?: number;
  signals: string[];
  evidence: string;
}

function boundedText(value: string | undefined): string {
  return typeof value === 'string' ? value.trim().slice(0, 120) : '';
}

async function requestJson(url: string): Promise<string> {
  let request: http.HttpRequest | undefined;
  try {
    request = http.createHttp();
    const response = await request.request(url, {
      method: http.RequestMethod.GET, expectDataType: http.HttpDataType.STRING,
      connectTimeout: 4500, readTimeout: 5500, usingCache: false, usingProxy: false,
      maxRedirects: 0, maxLimit: 32 * 1024, header: { 'Accept': 'application/json' }
    });
    if (response.responseCode === 200 && typeof response.result === 'string') {
      return response.result;
    }
  } catch {
    throw new Error('IP lookup unavailable');
  } finally {
    request?.destroy();
  }
  throw new Error('IP lookup unavailable');
}

export function parseExitAddress(body: string): ExitAddress {
  const query = JSON.parse(body) as IpQueryResponse;
  const address = boundedText(query?.ip);
  if (address.length > 45 || !/^(?:[\da-fA-F]*:[\da-fA-F.:]+|(?:\d{1,3}\.){3}\d{1,3})$/.test(address)) {
    throw new Error('IP lookup returned no address');
  }
  const location = [boundedText(query.location?.country), boundedText(query.location?.region),
    boundedText(query.location?.city)];
  const places = location.filter((part: string, index: number) => part !== '' && location.indexOf(part) === index);
  const operator = boundedText(query.isp?.isp) || boundedText(query.isp?.org);
  const owner = [boundedText(query.isp?.asn), operator].filter((part: string) => part !== '');
  return {
    address,
    location: places.join(' · '),
    provider: owner.join(' · '),
    networkType: query.risk?.is_datacenter === true ? 'IDC' : query.risk?.is_mobile === true ? 'MOB' : ''
  };
}

export function parseExitRisk(body: string): ExitRisk {
  const report = JSON.parse(body) as IpRiskResponse;
  if (report === null || (report.risk === undefined && report.network === undefined)) {
    throw new Error('IP lookup returned no risk data');
  }
  const score = report.risk?.score;
  const signals = report.risk?.signals;
  return {
    networkType: boundedText(report.network?.usage_type),
    score: !report.degraded && typeof score === 'number' && Number.isInteger(score) && score >= 0 && score <= 100 ?
      score : undefined,
    signals: Array.isArray(signals) ? signals.filter((signal: string) =>
      typeof signal === 'string' && /^[a-z0-9_-]{1,32}$/.test(signal)).slice(0, 10) : [],
    evidence: boundedText(report.evidence_state)
  };
}

export async function observeExitAddress(): Promise<ExitAddress> {
  return parseExitAddress(await requestJson('https://api.ipquery.io/?format=json'));
}

export async function lookUpExitRisk(address: string): Promise<ExitRisk> {
  return parseExitRisk(await requestJson('https://ip99.com/v1/ip/' + encodeURIComponent(address)));
}
