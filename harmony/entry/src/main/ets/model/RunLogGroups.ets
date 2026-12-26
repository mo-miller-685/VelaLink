export interface RunLogGroup {
  key: string;
  lines: string[];
}

const DATED_LOG = /^(\d{4}-\d{2}-\d{2})T\d{2}:\d{2}:\d{2}(?:Z|[+-]\d{2}:\d{2})\t(\d+)\t/;

export function groupRunLogs(lines: string[], mode: number, level: string): RunLogGroup[] {
  const groups = new Map<string, RunLogGroup>();
  for (let index = lines.length - 1; index >= 0; index--) {
    const line = lines[index];
    const header = DATED_LOG.exec(line);
    const content = header === null ? line.replace(/^\d\d:\d\d:\d\d\s+/, '') : line.slice(header[0].length);
    if (level === 'DNS' ? !/\[DNS(?: Server)?\]/.test(content) : level !== '' && !content.toUpperCase().startsWith(level + ' ')) {
      continue;
    }
    let key = '';
    if (header !== null) {
      const date = header[1];
      switch (mode) {
        case 1: key = date; break;
        case 2: key = date.slice(0, 7); break;
        case 3: key = date.slice(0, 4); break;
        default: key = 'session:' + header[2];
      }
    }
    let group = groups.get(key);
    if (group === undefined) {
      group = { key, lines: [] };
      groups.set(key, group);
    }
    group.lines.push(line);
  }
  return Array.from(groups.values());
}

export function runLogText(line: string, mode: number = 1): string {
  const header = DATED_LOG.exec(line);
  if (header === null) {
    return line;
  }
  const timestamp = mode === 1 ? line.slice(11, 19) : line.slice(0, 19).replace('T', ' ');
  return timestamp + ' ' + line.slice(header[0].length);
}
