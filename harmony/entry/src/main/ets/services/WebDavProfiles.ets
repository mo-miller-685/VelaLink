import { asset } from '@kit.AssetStoreKit';
import { url, util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { VpnRuntime } from '../model/VpnRuntime';
import { MAX_PROFILE_ARCHIVE } from '../vpn/VpnFiles';

export interface WebDavCard {
  id: string;
  name: string;
  host: string;
}

export interface WebDavCredentials {
  endpoint: string;
  username: string;
  password: string;
}

function alias(id: string): asset.AssetMap {
  const query: asset.AssetMap = new Map();
  query.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto('velalink.webdav.' + id));
  return query;
}

export function webDavEndpoint(value: string): url.URL | undefined {
  try {
    const endpoint = url.URL.parseURL(value.trim());
    if (endpoint.protocol === 'https:' && endpoint.hostname && !endpoint.username && !endpoint.password &&
      !endpoint.hash && endpoint.pathname && !endpoint.pathname.endsWith('/')) {
      return endpoint;
    }
  } catch {
    return undefined;
  }
  return undefined;
}

export function webDavCards(value: string): WebDavCard[] {
  try {
    const cards = JSON.parse(value) as WebDavCard[];
    return Array.isArray(cards) ? cards.filter((card: WebDavCard) =>
      !!card && typeof card.id === 'string' && typeof card.name === 'string' && typeof card.host === 'string') : [];
  } catch {
    return [];
  }
}

export async function saveWebDavCredentials(id: string, credentials: WebDavCredentials): Promise<void> {
  const fields = alias(id);
  fields.set(asset.Tag.SECRET, new util.TextEncoder().encodeInto(JSON.stringify(credentials)));
  fields.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
  await asset.add(fields);
}

export async function readWebDavCredentials(id: string): Promise<WebDavCredentials> {
  const query = alias(id);
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
  const result = await asset.query(query);
  const secret = result[0]?.get(asset.Tag.SECRET);
  if (!(secret instanceof Uint8Array)) {
    throw new Error('Missing WebDAV credentials');
  }
  return JSON.parse(util.TextDecoder.create('utf-8').decodeToString(secret)) as WebDavCredentials;
}

export async function removeWebDavCredentials(id: string): Promise<void> {
  try {
    await asset.remove(alias(id));
  } catch (error) {
    if ((error as BusinessError).code !== 24000002) {
      throw new Error((error as BusinessError).message);
    }
  }
}

export function profileArchive(runtime: VpnRuntime): ArrayBuffer {
  const bytes = new util.TextEncoder().encodeInto(runtime.exportProfiles());
  if (bytes.byteLength > MAX_PROFILE_ARCHIVE) {
    throw new Error('备份文件最大为 16 MiB');
  }
  return bytes.buffer as ArrayBuffer;
}

export async function restoreProfileArchive(runtime: VpnRuntime, content: string): Promise<void> {
  const error = await runtime.action('restoreProfiles', content);
  if (error) {
    throw new Error(error);
  }
}
