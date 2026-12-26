import { accessibility } from '@kit.AccessibilityKit';
import { displaySync } from '@kit.ArkGraphics2D';
import { FluidMotion } from '../model/FluidMotion';
import { drawFluid } from '../ui/FluidArt';
import { BACKGROUND } from '../ui/Theme';

const ART_WIDTH = 660;
const ART_HEIGHT = 528;
const FRAME_RATE = 30;
const FRAME_SECONDS = 1 / FRAME_RATE;

export class FluidFeedback {
  private listener?: (phase: string) => void;

  attach(listener?: (phase: string) => void): void {
    this.listener = listener;
  }

  show(phase: string): void {
    this.listener?.(phase);
  }
}

@Component
export struct FluidCanvas {
  @Prop @Watch('motionChanged') phase: string = 'idle';
  @Prop @Watch('motionChanged') active: boolean = false;
  @Prop compact: boolean = false;
  feedback?: FluidFeedback;

  private context: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private motion: FluidMotion = new FluidMotion();
  private display?: displaySync.DisplaySync;
  private ready = false;
  private playing = false;
  private lastFrame = 0;
  private reducedMotion = false;
  private observingMotion = false;
  private readonly frameListener = (frame: displaySync.IntervalInfo): void => { this.onFrame(frame.timestamp); };
  private readonly motionListener = (enabled: boolean): void => {
    this.reducedMotion = enabled;
    this.refresh();
  };

  aboutToAppear(): void {
    this.motion.setPhase(this.phase);
    this.motion.snap();
    this.feedback?.attach((phase: string): void => { this.setPhase(phase); });
    if (canIUse('SystemCapability.BarrierFree.Accessibility.Core')) {
      this.reducedMotion = accessibility.isAnimationReduceEnabledSync();
      accessibility.onAnimationReduceStateChange(this.motionListener);
      this.observingMotion = true;
    }
    try {
      const display = displaySync.create();
      display.setExpectedFrameRateRange({ min: 15, expected: FRAME_RATE, max: FRAME_RATE });
      display.on('frame', this.frameListener);
      this.display = display;
    } catch {
      this.display = undefined;
    }
  }

  aboutToDisappear(): void {
    this.feedback?.attach();
    this.stopFrames();
    this.display?.off('frame', this.frameListener);
    this.display = undefined;
    if (this.observingMotion) {
      accessibility.offAnimationReduceStateChange(this.motionListener);
      this.observingMotion = false;
    }
  }

  private motionChanged(): void {
    this.setPhase(this.phase);
  }

  private setPhase(phase: string): void {
    this.motion.setPhase(phase);
    this.refresh();
  }

  private refresh(): void {
    if (this.reducedMotion || this.display === undefined) {
      this.motion.snap();
    }
    if (!this.ready || !this.active) {
      this.stopFrames();
      return;
    }
    if (this.reducedMotion || !this.motion.moving || this.display === undefined) {
      this.stopFrames();
      this.draw();
    } else if (!this.playing) {
      this.playing = true;
      this.display.start();
    }
  }

  private stopFrames(): void {
    if (this.playing) {
      this.display?.stop();
      this.playing = false;
    }
    this.lastFrame = 0;
  }

  private onFrame(timestamp: number): void {
    if (!this.ready || !this.active || !this.playing) {
      this.stopFrames();
      return;
    }
    const elapsed = this.lastFrame === 0 ? FRAME_SECONDS : (timestamp - this.lastFrame) / 1_000_000_000;
    if (elapsed < FRAME_SECONDS - 0.001) {
      return;
    }
    this.lastFrame = timestamp;
    this.motion.advance(Math.min(0.067, elapsed));
    this.draw();
    if (!this.motion.moving) {
      this.stopFrames();
    }
  }

  private draw(): void {
    const context = this.context;
    const width = context.width;
    const height = context.height;
    if (width <= 0 || height <= 0) {
      return;
    }
    context.clearRect(0, 0, width, height);
    context.save();
    context.translate(width / 2, height / 2);
    context.scale(width / ART_WIDTH, height / ART_HEIGHT);
    drawFluid(context, this.motion.pose, this.motion.time);
    context.restore();
  }

  build() {
    Stack() {
      if (this.active) {
        Canvas(this.context)
          .width('100%').height('100%')
          .onReady(() => {
            this.ready = true;
            this.refresh();
          })
          .onDisAppear(() => {
            this.ready = false;
            this.stopFrames();
          })
      }
    }
    .width('100%').aspectRatio(1.25).constraintSize({ maxHeight: this.compact ? 156 : 312 })
    .backgroundColor(BACKGROUND).hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
  }
}
