export const ROUTE_SHELL: string = 'shell';
export const ROUTE_IMPORT: string = 'import';
export const ROUTE_PREVIEW: string = 'preview';
export const ROUTE_MANAGE: string = 'manage';
export const ROUTE_ROUTES_ROOT: string = 'routes-root';
export const ROUTE_ORDER: string = 'order';
export const ROUTE_PROFILE: string = 'profile';
export const ROUTE_PROFILE_SOURCE: string = 'profile-source';
export const ROUTE_NODES: string = 'nodes';
export const ROUTE_GROUPS: string = 'groups';
export const ROUTE_TUN: string = 'tun';
export const ROUTE_DNS: string = 'dns';
export const ROUTE_CORE_TOOLS: string = 'core-tools';
export const ROUTE_APPS: string = 'apps';
export const ROUTE_DIAGNOSTICS: string = 'diagnostics';
export const ROUTE_LOGS: string = 'logs';
export const ROUTE_USAGE: string = 'usage';
export const ROUTE_CONNECTIONS: string = 'connections';
export const ROUTE_FLOW: string = 'flow';
export const ROUTE_ABOUT: string = 'about';
export const ROUTE_THEME: string = 'theme';
export const ROUTE_BACKUP: string = 'profile-backup';
export const ROUTE_WEBDAV: string = 'webdav';
export const ROUTE_SUBSCRIPTIONS: string = 'subscriptions';

export const NODE_MODE_SPEED: string = 'speed';
export const NODE_MODE_SELECT: string = 'select';
export const PROFILE_SOURCE_RULES: number = 2;

export interface ProfileRoute {
  id: string;
  index: number;
  section?: number;
}

export interface NodeRoute {
  id: string;
  mode: string;
}

export interface FlowRoute {
  id: string;
}

export interface WebDavRoute {
  id: string;
}

export interface CoreToolsRoute {
  section: number;
}
