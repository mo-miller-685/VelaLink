import glyphs from './symbols.json'

export type IconName = keyof typeof glyphs

export function Icon({ name, size = 18, selected = false }: { name: IconName; size?: number; selected?: boolean }) {
  const glyph = glyphs[name]
  const paths = selected && 'selected' in glyph ? glyph.selected : glyph.paths
  return <svg aria-hidden="true" focusable="false" className="icon" width={size} height={size} viewBox="0 0 256 256" fill="currentColor">
    {paths.map((path) => <path key={path} d={path} />)}
  </svg>
}
