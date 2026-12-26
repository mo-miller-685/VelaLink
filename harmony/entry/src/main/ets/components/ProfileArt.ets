import { FluidPose } from '../model/FluidMotion';
import { drawFluid } from '../ui/FluidArt';
import { hslToRgba, paletteHue } from '../ui/Format';

@Component
export struct ProfileArtView {
  @Prop @Watch('draw') seed: number = 0;
  @Prop @Watch('draw') compact: boolean = false;
  private ready: boolean = false;
  private context: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));

  private draw(): void {
    const context = this.context;
    const width = context.width;
    const height = context.height;
    if (!this.ready || width <= 0 || height <= 0) {
      return;
    }
    const hue = paletteHue(this.seed);
    const phase = (this.seed % 19) * 0.61 + 0.8;
    const pose: FluidPose = { amplitude: 0.65 + this.seed % 5 * 0.08, saturation: 67, speed: 0, hue, scale: 1 };
    const scale = Math.min(width / 250, height / 178);
    context.clearRect(0, 0, width, height);
    context.save();
    context.translate(width * 0.75, height * 0.49);
    context.scale(scale, scale);
    context.globalAlpha = this.compact ? 0.24 : 0.42;
    drawFluid(context, pose, phase, this.compact ? 6 : 10, 2);
    context.restore();

    const shade = context.createLinearGradient(0, 0, width, 0);
    shade.addColorStop(0, hslToRgba(hue + 6, 49, 14));
    shade.addColorStop(0.54, hslToRgba(hue + 6, 49, 14, 0.69));
    shade.addColorStop(1, hslToRgba(hue + 6, 49, 14, 0.64));
    context.fillStyle = shade;
    context.fillRect(0, 0, width, height);
  }

  build() {
    Stack({ alignContent: Alignment.End }) {
      Canvas(this.context).width('60%').height('100%')
        .onReady(() => {
          this.ready = true;
          this.draw();
        })
    }
    .width('100%').height('100%')
    .backgroundColor(hslToRgba(paletteHue(this.seed) + 6, 49, 14))
    .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
  }
}
