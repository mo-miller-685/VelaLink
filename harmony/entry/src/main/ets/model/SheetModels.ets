import { AppRule, ProfileInfo } from '../vpn/VpnFiles';

export interface SheetChoice {
  label: string;
  detail: string;
  selected: boolean;
}

export interface SheetNode {
  name: string;
}

export interface NodeSelectCommand {
  id: string;
  index: number;
}

export interface ProfileActionCommand {
  id: string;
  index: number;
  text: string;
}

export interface GroupSelectCommand {
  id: string;
  group: string;
  member: string;
}

export interface NodeProbeCommand {
  id: string;
  index: number;
  text: string;
}

export interface AppSettingsCommand {
  fallback: string;
  apps: AppRule[];
}

export class SheetController {
  openPolicy: (policy: number) => void = (_policy: number): void => {};
  openMode: (family: number) => void = (_family: number): void => {};
  openNodePreview: (profile: ProfileInfo) => void = (_profile: ProfileInfo): void => {};
  openRename: (profile: ProfileInfo) => void = (_profile: ProfileInfo): void => {};
  openRemove: (profile: ProfileInfo) => void = (_profile: ProfileInfo): void => {};
  openClose: (id: string, title: string) => void = (_id: string, _title: string): void => {};
  openMessage: (title: string, message: string) => void = (_title: string, _message: string): void => {};
}
