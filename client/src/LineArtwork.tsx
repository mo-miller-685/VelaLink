import { useEffect, useRef } from 'react'

const palettes = [222, 174, 198, 211, 185, 230, 204, 168, 217, 190, 225, 180]

export function LineArtwork({ id }: { id: string }) {
  const canvas = useRef<HTMLCanvasElement>(null)

  useEffect(() => {
    const surface = canvas.current
    const context = surface?.getContext('2d')
    if (!surface || !context) return
    const key = Array.from(id).reduce((value, char) => (Math.imul(value, 31) + char.charCodeAt(0)) >>> 0, 0)
    const hue = palettes[key % palettes.length]
    let seed = (key + 1) * 2654435761 >>> 0
    const random = () => {
      seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0
      return seed / 4294967296
    }
    const phase = random() * 6.28
    const bend = 35 + random() * 55
    const center = 245 + random() * 65
    const kind = key % 6
    const color = (lightness: number, saturation = 65) => 'hsl(' + hue + ',' + saturation + '%,' + lightness + '%)'
    context.setTransform(2, 0, 0, 2, 0, 0)
    const backdrop = context.createLinearGradient(0, 180, 360, 0)
    backdrop.addColorStop(0, color(39))
    backdrop.addColorStop(1, color(68))
    context.fillStyle = backdrop
    context.fillRect(0, 0, 360, 180)
    for (let layer = 0; layer < 26; layer += 1) {
      const depth = layer / 25
      const offset = layer * 8
      const paint = context.createLinearGradient(130 + depth * 70, 15, 340 - depth * 35, 170)
      paint.addColorStop(0, color(44 + depth * 8))
      paint.addColorStop(.32, color(79 + depth * 8, 72))
      paint.addColorStop(.55, color(60 + depth * 8, 70))
      paint.addColorStop(.82, color(37 + depth * 10))
      paint.addColorStop(1, color(64 + depth * 8))
      context.fillStyle = paint
      context.strokeStyle = 'rgba(255,255,255,.19)'
      context.lineWidth = .55
      context.beginPath()
      if (kind === 0) {
        const x = 125 + offset
        context.moveTo(x, -25)
        context.bezierCurveTo(x - bend, 55, x + bend + 85, 90, x + 15, 205)
        context.lineTo(x + 13, 205)
        context.bezierCurveTo(x + bend + 98, 90, x - bend + 13, 55, x + 13, -25)
      } else if (kind === 1) {
        context.ellipse(center - depth * 45, 90 + Math.sin(phase) * 20, 145 - depth * 115, 108 - depth * 83, -.65 + depth * .55, 0, Math.PI * 2)
      } else if (kind === 2) {
        const y = -85 + offset
        context.moveTo(105, y)
        context.bezierCurveTo(205, y - bend, 235, y + bend, 390, y - 15)
        context.lineTo(390, y + 1)
        context.bezierCurveTo(235, y + bend + 16, 205, y - bend + 16, 105, y + 16)
      } else if (kind === 3) {
        context.save()
        context.translate(center, 100)
        context.rotate(depth * 5.8 + phase)
        context.moveTo(0, 0)
        context.bezierCurveTo(-70, -115, 35, -180, 85, -100)
        context.bezierCurveTo(105, -40, 25, -15, 0, 0)
        context.restore()
      } else if (kind === 4) {
        const x = 95 + offset
        context.moveTo(x, -15)
        context.bezierCurveTo(x + 150, 25, x - 75, 120, x + 110, 195)
        context.lineTo(x + 118, 195)
        context.bezierCurveTo(x - 67, 120, x + 158, 25, x + 8, -15)
      } else {
        const x = 105 + offset
        context.moveTo(x, -20)
        context.quadraticCurveTo(x + bend, 35, x + 25, 75)
        context.quadraticCurveTo(x - 35, 125, x + 95, 205)
        context.lineTo(x + 108, 205)
        context.quadraticCurveTo(x - 22, 125, x + 38, 75)
        context.quadraticCurveTo(x + bend + 13, 35, x + 13, -20)
      }
      context.closePath()
      context.fill()
      context.stroke()
    }
    const veil = context.createLinearGradient(0, 0, 360, 0)
    veil.addColorStop(0, color(33, 48))
    veil.addColorStop(.28, color(38, 48))
    veil.addColorStop(.78, 'hsla(' + hue + ',48%,40%,0)')
    context.fillStyle = veil
    context.fillRect(0, 0, 360, 180)
    const shade = context.createLinearGradient(0, 0, 0, 180)
    shade.addColorStop(0, 'rgba(0,0,0,.32)')
    shade.addColorStop(.42, 'rgba(0,0,0,.03)')
    shade.addColorStop(1, 'rgba(0,0,0,.47)')
    context.fillStyle = shade
    context.fillRect(0, 0, 360, 180)
  }, [id])

  return <canvas ref={canvas} className="line-artwork" width={720} height={360} aria-hidden="true" />
}

