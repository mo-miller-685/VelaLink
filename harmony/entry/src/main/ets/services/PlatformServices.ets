import { common, Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { systemShare } from '@kit.ShareKit';
import { MAX_PROFILE } from '../vpn/VpnFiles';

export const SHARE_ACTION: string = 'ohos.want.action.sendData';

export interface SharedProfile {
  value: string;
  uri: string;
  name: string;
  error: string;
}

export function emptySharedProfile(): SharedProfile {
  return { value: '', uri: '', name: '', error: '' };
}

export interface ScanOutcome {
  value: string;
  error: string;
  cancelled: boolean;
}

export interface PickOutcome {
  uri: string;
  name: string;
  error: string;
  cancelled: boolean;
}

export interface SaveOutcome {
  saved: boolean;
  error: string;
}

export class PlatformServices {
  private static shareController: systemShare.ShareController | undefined = undefined;

  static canScan(): boolean {
    return canIUse('SystemCapability.Multimedia.Scan.ScanBarcode');
  }

  static async scan(context: common.UIAbilityContext): Promise<ScanOutcome> {
    if (canIUse('SystemCapability.Multimedia.Scan.ScanBarcode')) {
      try {
        const options: scanBarcode.ScanOptions = {
          scanTypes: [scanCore.ScanType.QR_CODE],
          enableMultiMode: false,
          enableAlbum: true
        };
        const result = await scanBarcode.startScanForResult(context, options);
        return { value: result.originalValue, error: '', cancelled: false };
      } catch (error) {
        const code = (error as BusinessError).code;
        if (code === 1000500002) {
          return { value: '', error: '', cancelled: true };
        }
        hilog.warn(0x1111, 'VelaLink', 'Scan failed (%{public}d)', code ?? 0);
        return { value: '', error: '无法打开扫码，请粘贴订阅链接', cancelled: false };
      }
    }
    return { value: '', error: '请粘贴订阅链接或导入配置文件', cancelled: false };
  }

  static async pickYaml(context: common.UIAbilityContext): Promise<PickOutcome> {
    try {
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['配置文件|.yaml,.yml,.json,.txt'];
      const results = await new picker.DocumentViewPicker(context).select(options);
      if (results.length === 0) {
        return { uri: '', name: '', error: '', cancelled: true };
      }
      const name = new fileUri.FileUri(results[0]).name;
      return { uri: results[0], name: name, error: '', cancelled: false };
    } catch {
      return { uri: '', name: '', error: '无法选择配置文件，请重试', cancelled: false };
    }
  }

  static async saveDocument(context: common.UIAbilityContext, name: string, bytes: ArrayBuffer): Promise<SaveOutcome> {
    try {
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [name];
      const results = await new picker.DocumentViewPicker(context).save(options);
      if (results.length === 0) {
        return { saved: false, error: '' };
      }
      await PlatformServices.writeDocument(results[0], bytes, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      return { saved: true, error: '' };
    } catch {
      return { saved: false, error: '无法保存配置原文，请重试' };
    }
  }

  private static async writeDocument(path: string, bytes: ArrayBuffer, flags: number): Promise<void> {
    const file = await fileIo.open(path, flags);
    try {
      let offset = 0;
      while (offset < bytes.byteLength) {
        const count = await fileIo.write(file.fd, offset === 0 ? bytes : bytes.slice(offset), { offset });
        if (count <= 0) {
          throw new Error('Incomplete document write');
        }
        offset += count;
      }
    } finally {
      await fileIo.close(file);
    }
  }

  static async receiveProfile(want: Want): Promise<SharedProfile> {
    try {
      const records = (await systemShare.getSharedData(want)).getRecords();
      for (const record of records) {
        if (record.uri?.startsWith('file://')) {
          const name = new fileUri.FileUri(record.uri).name;
          if (/\.(ya?ml|json|txt)$/i.test(name)) {
            return { value: '', uri: record.uri, name, error: '' };
          }
        }
        const value = record.content?.trim() ?? '';
        if (value && value.length <= MAX_PROFILE &&
            (record.utd === uniformTypeDescriptor.UniformDataType.PLAIN_TEXT ||
             record.utd === uniformTypeDescriptor.UniformDataType.HYPERLINK)) {
          return { value, uri: '', name: '', error: '' };
        }
      }
      return { value: '', uri: '', name: '', error: '分享内容中没有可导入的订阅链接或配置文件' };
    } catch {
      return { value: '', uri: '', name: '', error: '无法读取系统分享的内容' };
    }
  }

  static share(context: common.UIAbilityContext, title: string, content: string): Promise<string> {
    return PlatformServices.showShare(context, { utd: uniformTypeDescriptor.UniformDataType.PLAIN_TEXT, title, content });
  }

  static shareLink(context: common.UIAbilityContext, title: string, content: string): Promise<string> {
    return PlatformServices.showShare(context, { utd: uniformTypeDescriptor.UniformDataType.HYPERLINK, title, content });
  }

  static async shareFile(context: common.UIAbilityContext, name: string, bytes: ArrayBuffer): Promise<string> {
    if (bytes.byteLength === 0 || bytes.byteLength > MAX_PROFILE) {
      return '配置文件为空或超过 2 MiB';
    }
    const now = Date.now();
    const folder = context.tempDir + '/profile-share-' + now + '-' + Math.floor(Math.random() * 1000000);
    let created = false;
    try {
      await PlatformServices.expireSharedFiles(context.tempDir, now);
      await fileIo.mkdir(folder);
      created = true;
      const path = folder + '/' + name;
      await PlatformServices.writeDocument(path, bytes,
        fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      const extension = name.slice(name.lastIndexOf('.'));
      const utd = uniformTypeDescriptor.getUniformDataTypeByFilenameExtension(extension,
        uniformTypeDescriptor.UniformDataType.FILE);
      const error = await PlatformServices.showShare(context, {
        utd: utd || uniformTypeDescriptor.UniformDataType.FILE,
        uri: fileUri.getUriFromPath(path)
      });
      if (error) {
        await PlatformServices.removeShareFolder(folder);
      }
      return error;
    } catch {
      if (created) {
        await PlatformServices.removeShareFolder(folder);
      }
      return '无法准备配置文件';
    }
  }

  private static async expireSharedFiles(path: string, now: number): Promise<void> {
    try {
      const names = await fileIo.listFile(path);
      for (const name of names) {
        const match = /^profile-share-(\d+)-\d+$/.exec(name);
        if (match && now - Number(match[1]) > 24 * 60 * 60 * 1000) {
          await PlatformServices.removeShareFolder(path + '/' + name);
        }
      }
    } catch {
      hilog.warn(0x1111, 'VelaLink', 'Could not list temporary share files');
    }
  }

  private static async removeShareFolder(folder: string): Promise<void> {
    try {
      await fileIo.rmdir(folder);
    } catch {
      // Temporary files can already have been removed by the system.
    }
  }

  private static async showShare(context: common.UIAbilityContext, record: systemShare.SharedRecord): Promise<string> {
    if (PlatformServices.shareController !== undefined) {
      return '系统分享已打开';
    }
    let controller: systemShare.ShareController | undefined;
    try {
      controller = new systemShare.ShareController(new systemShare.SharedData(record));
      const active = controller;
      controller.on('dismiss', () => {
        if (PlatformServices.shareController === active) {
          PlatformServices.shareController = undefined;
        }
      });
      PlatformServices.shareController = controller;
      await controller.show(context, {
        previewMode: systemShare.SharePreviewMode.DETAIL,
        selectionMode: systemShare.SelectionMode.SINGLE
      });
      return '';
    } catch {
      if (PlatformServices.shareController === controller) {
        PlatformServices.shareController = undefined;
      }
      return '无法打开系统分享，请重试';
    }
  }
}
