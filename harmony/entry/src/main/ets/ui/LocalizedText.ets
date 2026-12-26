export function localizedText(context: UIContext, value: ResourceStr): string {
  if (typeof value === 'string') {
    return value;
  }
  try {
    return context.getHostContext()?.resourceManager.getStringSync(value.id) ?? '';
  } catch {
    return '';
  }
}
