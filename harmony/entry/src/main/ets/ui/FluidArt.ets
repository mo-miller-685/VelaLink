import { FluidPose } from '../model/FluidMotion';
import { hslToRgba } from './Format';

const POINTS = 96;

interface FluidPoint {
  angle: number;
  cos: number;
  sin: number;
}

const POINT_DIRECTIONS: FluidPoint[] = [];
for (let index = 0; index < POINTS; index++) {
  const angle = index / POINTS * Math.PI * 2;
  POINT_DIRECTIONS.push({ angle, cos: Math.cos(angle), sin: Math.sin(angle) });
}

function drawLayer(context: CanvasRenderingContext2D, pose: FluidPose, time: number, fraction: number,
  step: number): void {
  const xOffset = 23 * Math.sin(fraction * 5 + time * 0.3);
  const xScale = 1.14 - fraction * 0.32;
  const yScale = 0.48 + fraction * 0.31;
  const firstWave = time * 0.8 + fraction * 3;
  const secondWave = -time * 0.6 + fraction * 5;
  const verticalWave = time * 0.35 + fraction * 4;
  context.save();
  context.rotate(fraction * 1.8 + time * 0.12);
  const gradient = context.createLinearGradient(-200, -140, 200, 160);
  gradient.addColorStop(0, hslToRgba(pose.hue + fraction * 22, pose.saturation, 94, 0.82));
  gradient.addColorStop(0.43, hslToRgba(pose.hue - 8 + fraction * 14, pose.saturation, 63 + fraction * 14, 0.8));
  gradient.addColorStop(1, hslToRgba(pose.hue + 12, pose.saturation, 38, 0.85));
  context.beginPath();
  for (let index = 0; index < POINT_DIRECTIONS.length; index += step) {
    const point = POINT_DIRECTIONS[index];
    const radius = 169 + pose.amplitude * (27 * Math.sin(point.angle * 3 + firstWave) +
      16 * Math.cos(point.angle * 5 + secondWave));
    const x = radius * point.cos * xScale + xOffset;
    const y = radius * point.sin * yScale + pose.amplitude * 30 * Math.sin(point.angle * 2 + verticalWave);
    if (index === 0) {
      context.moveTo(x, y);
    } else {
      context.lineTo(x, y);
    }
  }
  context.closePath();
  context.fillStyle = gradient;
  context.fill();
  context.strokeStyle = 'rgba(240,245,255,0.28)';
  context.lineWidth = 0.9;
  context.stroke();
  context.restore();
}

export function drawFluid(context: CanvasRenderingContext2D, pose: FluidPose, time: number,
  layers: number = 16, step: number = 1): void {
  context.save();
  context.scale(pose.scale, pose.scale);
  for (let layer = 0; layer < layers; layer++) {
    drawLayer(context, pose, time, layer / (layers - 1), step);
  }
  context.restore();
}
