const canvas = document.getElementById("fluid");
const g = canvas.getContext("2d");
const c = canvas;
let state = "idle",
  t = 0,
  last = 0,
  amp = 0.14,
  sat = 7,
  speed = 0.05,
  hue = 220,
  scale = 0.83;
const reduceMotion = matchMedia("(prefers-reduced-motion: reduce)");
const phases = {
  idle: { amp: 0.14, sat: 7, speed: 0.05, hue: 220, scale: 0.83 },
  starting: { amp: 1.2, sat: 73, speed: 1.4, hue: 249, scale: 1 },
  verifying: { amp: 0.6, sat: 62, speed: 0.65, hue: 202, scale: 0.95 },
  verified: { amp: 0.8, sat: 75, speed: 0.36, hue: 222, scale: 1 },
  unverified: { amp: 0.38, sat: 58, speed: 0.18, hue: 37, scale: 0.9 },
  stopping: { amp: 0.23, sat: 28, speed: 0.16, hue: 274, scale: 0.8 },
  failed: { amp: 0.35, sat: 63, speed: 0.09, hue: 355, scale: 0.84 },
  stopFailed: { amp: 0.45, sat: 65, speed: 0.22, hue: 15, scale: 0.88 },
};
function scheduleFluidFrame() {
  setTimeout(
    () => requestAnimationFrame(draw),
    reduceMotion.matches ? 232 : 24,
  );
}
function draw(now) {
  let dt = Math.min(0.05, (now - last) / 1000 || 0);
  last = now;
  const k = reduceMotion.matches ? 1 : 1 - Math.exp(-dt * 3);
  const target = phases[state] ?? phases.idle;
  amp += (target.amp - amp) * k;
  sat += (target.sat - sat) * k;
  speed += (target.speed - speed) * k;
  hue = (hue + (((target.hue - hue + 540) % 360) - 180) * k + 360) % 360;
  scale += (target.scale - scale) * k;
  if (!document.hidden && page === 0 && !subTitle) {
    if (!reduceMotion.matches)
      t += dt * speed;
    g.clearRect(0, 0, 660, 528);
    g.save();
    g.translate(330, 264);
    g.scale(scale, scale);
    for (let j = 0; j < 28; j++) {
      let f = j / 27;
      g.save();
      g.rotate(f * 1.8 + t * 0.12);
      let gr = g.createLinearGradient(-200, -140, 200, 160);
      gr.addColorStop(0, `hsla(${hue + f * 22},${sat}%,94%,.82)`);
      gr.addColorStop(
        0.43,
        `hsla(${hue - 8 + f * 14},${sat}%,${63 + f * 14}%,.8)`,
      );
      gr.addColorStop(1, `hsla(${hue + 12},${sat}%,38%,.85)`);
      g.beginPath();
      for (let i = 0; i <= 180; i++) {
        let a = (i / 180) * Math.PI * 2,
          r =
            169 +
            amp * 27 * Math.sin(a * 3 + t * 0.8 + f * 3) +
            amp * 16 * Math.cos(a * 5 - t * 0.6 + f * 5),
          x =
            r * Math.cos(a) * (1.14 - f * 0.32) +
            23 * Math.sin(f * 5 + t * 0.3),
          y =
            r * Math.sin(a) * (0.48 + f * 0.31) +
            amp * 30 * Math.sin(a * 2 + t * 0.35 + f * 4);
        i ? g.lineTo(x, y) : g.moveTo(x, y);
      }
      g.closePath();
      g.fillStyle = gr;
      g.fill();
      g.strokeStyle = "rgba(240,245,255,.28)";
      g.lineWidth = 0.9;
      g.stroke();
      g.restore();
    }
    g.restore();
  }
  scheduleFluidFrame();
}

const hues = [222, 174, 198, 211, 185, 230, 204, 168, 217, 190, 225, 180];
function palette(index) {
  const hue = 168 + ((hues[index % hues.length] - 168 + Math.floor(index / hues.length) * 7.37) % 63);
  return [`hsl(${hue},65%,${39 + (index % 4) * 1.5}%)`, hue];
}
const lowQuality =
  (navigator.hardwareConcurrency || 4) <= 4 ||
  (navigator.deviceMemory || 4) <= 2;
function randomSeed(k) {
  let x = ((k + 1) * 2654435761) >>> 0;
  return () => {
    x = (Math.imul(x, 1664525) + 1013904223) >>> 0;
    return x / 4294967296;
  };
}
function generateArt(i) {
  let k = i,
    [base, h] = palette(i),
    r = randomSeed(k),
    cv = document.createElement("canvas"),
    d = lowQuality ? 1 : 2;
  cv.width = 360 * d;
  cv.height = 180 * d;
  let c = cv.getContext("2d");
  c.scale(d, d);
  let n = lowQuality ? 15 : 26,
    phase = r() * 6.28,
    bend = 35 + r() * 55,
    center = 245 + r() * 65,
    kind = k % 6;
  const col = (l, s = 65) => `hsl(${h},${s}%,${l}%)`;
  let bg = c.createLinearGradient(0, 180, 360, 0);
  bg.addColorStop(0, col(39));
  bg.addColorStop(1, col(68));
  c.fillStyle = bg;
  c.fillRect(0, 0, 360, 180);
  for (let j = 0; j < n; j++) {
    let f = j / (n - 1),
      u = j * 8,
      gr = c.createLinearGradient(130 + f * 70, 15, 340 - f * 35, 170);
    gr.addColorStop(0, col(44 + f * 8));
    gr.addColorStop(0.32, col(79 + f * 8, 72));
    gr.addColorStop(0.55, col(60 + f * 8, 70));
    gr.addColorStop(0.82, col(37 + f * 10));
    gr.addColorStop(1, col(64 + f * 8));
    c.fillStyle = gr;
    c.strokeStyle = "rgba(255,255,255,.19)";
    c.lineWidth = 0.55;
    c.beginPath();
    if (kind === 0) {
      let x = 125 + u;
      c.moveTo(x, -25);
      c.bezierCurveTo(x - bend, 55, x + bend + 85, 90, x + 15, 205);
      c.lineTo(x + 13, 205);
      c.bezierCurveTo(x + bend + 98, 90, x - bend + 13, 55, x + 13, -25);
    } else if (kind === 1) {
      c.ellipse(
        center - f * 45,
        90 + Math.sin(phase) * 20,
        145 - f * 115,
        108 - f * 83,
        -0.65 + f * 0.55,
        0,
        Math.PI * 2,
      );
    } else if (kind === 2) {
      let y = -85 + u;
      c.moveTo(105, y);
      c.bezierCurveTo(205, y - bend, 235, y + bend, 390, y - 15);
      c.lineTo(390, y + 1);
      c.bezierCurveTo(235, y + bend + 16, 205, y - bend + 16, 105, y + 16);
    } else if (kind === 3) {
      let a = f * 5.8 + phase;
      c.save();
      c.translate(center, 100);
      c.rotate(a);
      c.moveTo(0, 0);
      c.bezierCurveTo(-70, -115, 35, -180, 85, -100);
      c.bezierCurveTo(105, -40, 25, -15, 0, 0);
      c.restore();
    } else if (kind === 4) {
      let x = 95 + u;
      c.moveTo(x, -15);
      c.bezierCurveTo(x + 150, 25, x - 75, 120, x + 110, 195);
      c.lineTo(x + 118, 195);
      c.bezierCurveTo(x - 67, 120, x + 158, 25, x + 8, -15);
    } else {
      let x = 105 + u;
      c.moveTo(x, -20);
      c.quadraticCurveTo(x + bend, 35, x + 25, 75);
      c.quadraticCurveTo(x - 35, 125, x + 95, 205);
      c.lineTo(x + 108, 205);
      c.quadraticCurveTo(x - 22, 125, x + 38, 75);
      c.quadraticCurveTo(x + bend + 13, 35, x + 13, -20);
    }
    c.closePath();
    c.fill();
    c.stroke();
  }
  let veil = c.createLinearGradient(0, 0, 360, 0);
  veil.addColorStop(0, col(37, 48));
  veil.addColorStop(0.28, col(40, 48));
  veil.addColorStop(0.78, `hsla(${h},48%,40%,0)`);
  c.fillStyle = veil;
  c.fillRect(0, 0, 360, 180);
  let shade = c.createLinearGradient(0, 0, 0, 180);
  shade.addColorStop(0, "rgba(0,0,0,.29)");
  shade.addColorStop(0.35, "rgba(0,0,0,0)");
  shade.addColorStop(0.55, "rgba(0,0,0,.04)");
  shade.addColorStop(1, "rgba(0,0,0,.48)");
  c.fillStyle = shade;
  c.fillRect(0, 0, 360, 180);
  return cv.toDataURL("image/webp", 0.88);
}
function city(n) {
  return `<span class="geo-placeholder" aria-label="${esc(n)}">${esc(n.split(" · ").pop().slice(0, 2) || "—")}</span>`;
}

scheduleFluidFrame();
