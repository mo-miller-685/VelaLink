import { useEffect, useRef } from 'react'

export type FluidState = 'disconnected' | 'connecting' | 'connected'

const width = 660
const height = 528
const targets = {
  disconnected: { amplitude: .14, saturation: 7, speed: .05, hue: 220, scale: .83 },
  connecting: { amplitude: 1.2, saturation: 73, speed: 1.4, hue: 249, scale: 1 },
  connected: { amplitude: .8, saturation: 75, speed: .36, hue: 222, scale: 1 },
}
const motionKeys = ['amplitude', 'saturation', 'speed', 'hue', 'scale'] as const
type Motion = (typeof targets)[FluidState] & { phase: number }

function drawFluid(context: CanvasRenderingContext2D, motion: Motion) {
  const { amplitude, saturation, hue, scale, phase } = motion
  context.clearRect(0, 0, width, height)
  context.save()
  context.translate(width / 2, height / 2)
  context.scale(scale, scale)

  // The geometry and three motion states come from the mobile VelaLink v0.25 prototype.
  for (let layer = 0; layer < 28; layer += 1) {
    const fraction = layer / 27
    context.save()
    context.rotate(fraction * 1.8 + phase * .12)
    const gradient = context.createLinearGradient(-200, -140, 200, 160)
    gradient.addColorStop(0, 'hsla(' + (hue + fraction * 22) + ',' + saturation + '%,94%,.82)')
    gradient.addColorStop(.43, 'hsla(' + (hue - 8 + fraction * 14) + ',' + saturation + '%,' + (63 + fraction * 14) + '%,.8)')
    gradient.addColorStop(1, 'hsla(' + (hue + 12) + ',' + saturation + '%,38%,.85)')
    context.beginPath()
    for (let point = 0; point <= 180; point += 1) {
      const angle = point / 180 * Math.PI * 2
      const radius = 169 + amplitude * 27 * Math.sin(angle * 3 + phase * .8 + fraction * 3)
        + amplitude * 16 * Math.cos(angle * 5 - phase * .6 + fraction * 5)
      const x = radius * Math.cos(angle) * (1.14 - fraction * .32) + 23 * Math.sin(fraction * 5 + phase * .3)
      const y = radius * Math.sin(angle) * (.48 + fraction * .31) + amplitude * 30 * Math.sin(angle * 2 + phase * .35 + fraction * 4)
      if (point) context.lineTo(x, y)
      else context.moveTo(x, y)
    }
    context.closePath()
    context.fillStyle = gradient
    context.fill()
    context.strokeStyle = 'rgba(240,245,255,.28)'
    context.lineWidth = .9
    context.stroke()
    context.restore()
  }
  context.restore()
}

export function FluidConnection({ state }: { state: FluidState }) {
  const canvas = useRef<HTMLCanvasElement>(null)
  const motion = useRef<Motion>({ ...targets[state], phase: 0 })

  useEffect(() => {
    const surface = canvas.current
    const context = surface?.getContext('2d')
    if (!surface || !context) return
    const preference = matchMedia('(prefers-reduced-motion: reduce)')
    const target = targets[state]
    let frame = 0
    let previous = 0

    const animate = (now: number) => {
      const elapsed = previous ? Math.min(.05, (now - previous) / 1000) : 0
      previous = now
      const reduced = preference.matches
      const weight = reduced ? 1 : 1 - Math.exp(-elapsed * 3)
      const shape = motion.current
      for (const key of motionKeys) shape[key] += (target[key] - shape[key]) * weight
      if (!reduced) shape.phase += elapsed * shape.speed
      drawFluid(context, shape)
      if (!reduced && !document.hidden) frame = requestAnimationFrame(animate)
    }

    const restart = () => {
      cancelAnimationFrame(frame)
      previous = 0
      if (!document.hidden) animate(performance.now())
    }
    const resize = () => {
      const bounds = surface.getBoundingClientRect()
      const density = Math.min(devicePixelRatio || 1, 2)
      surface.width = Math.max(1, Math.round(bounds.width * density))
      surface.height = Math.max(1, Math.round(bounds.height * density))
      context.setTransform(surface.width / width, 0, 0, surface.height / height, 0, 0)
      restart()
    }
    const observer = new ResizeObserver(resize)
    observer.observe(surface)
    preference.addEventListener('change', restart)
    document.addEventListener('visibilitychange', restart)
    resize()
    return () => {
      cancelAnimationFrame(frame)
      observer.disconnect()
      preference.removeEventListener('change', restart)
      document.removeEventListener('visibilitychange', restart)
    }
  }, [state])

  return <canvas ref={canvas} className="fluid-canvas" data-state={state} width={width} height={height} aria-hidden="true" />
}

