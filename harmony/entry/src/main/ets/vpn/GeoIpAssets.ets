import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { ensureDir, writeAtomic } from './VpnFiles';

const GEOIP_ASSET = 'mihomo/geoip.metadb';
const GEOIP_ASSET_SIZE = 8518834;

export async function prepareGeoIp(context: common.Context, home: string): Promise<string> {
  const path = home + '/geoip.metadb';
  if (fileIo.accessSync(path) && fileIo.statSync(path).size === GEOIP_ASSET_SIZE) {
    return path;
  }
  const database = await context.resourceManager.getRawFileContent(GEOIP_ASSET);
  if (database.byteLength !== GEOIP_ASSET_SIZE) {
    throw new Error('安装包中的 GeoIP 数据不完整');
  }
  ensureDir(home);
  writeAtomic(path, database);
  return path;
}
