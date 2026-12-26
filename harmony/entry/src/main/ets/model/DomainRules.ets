export function domainPattern(value: string): boolean {
  const domain = value.startsWith('+.') ? value.slice(2) : value;
  return domain.length <= 253 && /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*$/i.test(domain);
}
