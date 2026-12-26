export interface FluidPose {
  amplitude: number;
  saturation: number;
  speed: number;
  hue: number;
  scale: number;
}

const IDLE: FluidPose = { amplitude: 0.14, saturation: 7, speed: 0, hue: 220, scale: 0.83 };
const PHASES = new Map<string, FluidPose>([
  ['idle', IDLE],
  ['starting', { amplitude: 1.2, saturation: 73, speed: 1.4, hue: 249, scale: 1 }],
  ['verifying', { amplitude: 0.6, saturation: 62, speed: 0.65, hue: 202, scale: 0.95 }],
  ['verified', { amplitude: 0.8, saturation: 75, speed: 0.36, hue: 222, scale: 1 }],
  ['unverified', { amplitude: 0.38, saturation: 58, speed: 0.18, hue: 37, scale: 0.9 }],
  ['stopping', { amplitude: 0.23, saturation: 28, speed: 0.16, hue: 274, scale: 0.8 }],
  ['failed', { amplitude: 0.35, saturation: 63, speed: 0, hue: 355, scale: 0.84 }],
  ['stopFailed', { amplitude: 0.45, saturation: 65, speed: 0.22, hue: 15, scale: 0.88 }]
]);

const SPRING_RATE = 10;

class FluidSpring {
  value: number;
  private tolerance: number;
  private velocity = 0;

  constructor(value: number, tolerance: number) {
    this.value = value;
    this.tolerance = tolerance;
  }

  snap(value: number): void {
    this.value = value;
    this.velocity = 0;
  }

  advance(goal: number, dt: number, decay: number, wrap: number = 0): boolean {
    let offset = this.value - goal;
    if (wrap > 0) {
      offset -= wrap * Math.round(offset / wrap);
    }
    const impulse = this.velocity + SPRING_RATE * offset;
    const distance = (offset + impulse * dt) * decay;
    const velocity = (this.velocity - SPRING_RATE * impulse * dt) * decay;
    if (Math.abs(distance) < this.tolerance && Math.abs(velocity) < SPRING_RATE * this.tolerance) {
      this.snap(goal);
      return false;
    }
    this.value = goal + distance;
    this.velocity = velocity;
    return true;
  }
}

export class FluidMotion {
  private amplitude = new FluidSpring(IDLE.amplitude, 0.0005);
  private saturation = new FluidSpring(IDLE.saturation, 0.05);
  private speed = new FluidSpring(IDLE.speed, 0.0005);
  private hue = new FluidSpring(IDLE.hue, 0.05);
  private scale = new FluidSpring(IDLE.scale, 0.0005);
  private target: FluidPose = IDLE;
  private settling = false;
  time = 0;

  setPhase(phase: string): void {
    const next = PHASES.get(phase) ?? IDLE;
    if (this.target !== next) {
      this.target = next;
      this.settling = true;
    }
  }

  get moving(): boolean {
    return this.settling || this.target.speed > 0;
  }

  get pose(): FluidPose {
    return { amplitude: this.amplitude.value, saturation: this.saturation.value,
      speed: this.speed.value, hue: this.hue.value, scale: this.scale.value };
  }

  snap(): void {
    this.amplitude.snap(this.target.amplitude);
    this.saturation.snap(this.target.saturation);
    this.speed.snap(this.target.speed);
    this.hue.snap(this.target.hue);
    this.scale.snap(this.target.scale);
    this.settling = false;
  }

  advance(dt: number): void {
    const previousSpeed = this.speed.value;
    if (this.settling) {
      const decay = Math.exp(-SPRING_RATE * dt);
      const amp = this.amplitude.advance(this.target.amplitude, dt, decay);
      const sat = this.saturation.advance(this.target.saturation, dt, decay);
      const speed = this.speed.advance(this.target.speed, dt, decay);
      const hue = this.hue.advance(this.target.hue, dt, decay, 360);
      const scale = this.scale.advance(this.target.scale, dt, decay);
      this.settling = amp || sat || speed || hue || scale;
    }
    this.time += dt * (previousSpeed + this.speed.value) * 0.5;
  }
}
