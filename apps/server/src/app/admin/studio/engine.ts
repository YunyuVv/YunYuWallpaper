import { dimensions, frames, type Recipe } from "./model.ts";
import { glass } from "./glass.ts";
import { renderFrost } from "./frost.ts";

const height = 900;
const tau = Math.PI * 2;

/** 所有随机选择都来自作品种子，绘制顺序与画布物理尺寸无关。 */
function randomStream(seed: number) {
  return () => {
    seed = (Math.imul(1664525, seed) + 1013904223) >>> 0;
    let x = Math.imul(seed ^ (seed >>> 16), 0x7feb352d);
    x = Math.imul(x ^ (x >>> 15), 0x846ca68b);
    return ((x ^ (x >>> 16)) >>> 0) / 4294967296;
  };
}

/** 在固定高的逻辑画布上作画，横向随画幅扩展，圆和笔触始终等比缩放。 */
function scene(ctx: CanvasRenderingContext2D, recipe: Recipe) {
  const w = height / frames[recipe.frame].ratio;
  const random = randomStream(recipe.seed);
  const [dark, mid, light, sun] = recipe.colors;
  ctx.scale(ctx.canvas.width / w, ctx.canvas.height / height);

  /** 沿指定方向均匀布置色标。 */
  function ramp(y: number, end: number, colors: string[], dx = 0) {
    const gradient = ctx.createLinearGradient(0, y, dx, end);
    colors.forEach((color, i) => gradient.addColorStop(i / (colors.length - 1), color));
    return gradient;
  }

  /** 在指定位置绘制实心圆或星点。 */
  function dot(x: number, y: number, radius: number, fill: string | CanvasGradient) {
    ctx.fillStyle = fill;
    ctx.beginPath();
    ctx.arc(x, y, radius, 0, tau);
    ctx.fill();
  }

  /** 柔光边缘以同色渐隐，避免引入灰黑色边框。 */
  function glow(x: number, y: number, radius: number, color: string) {
    const gradient = ctx.createRadialGradient(x, y, 0, x, y, radius);
    gradient.addColorStop(0, color);
    gradient.addColorStop(1, color.slice(0, 7) + "00");
    ctx.fillStyle = gradient;
    ctx.fillRect(x - radius, y - radius, radius * 2, radius * 2);
  }

  /** 背景完全覆盖画布，JPEG 与 PNG 保持相同底色。 */
  function background(...colors: string[]) {
    ctx.fillStyle = ramp(0, height, colors);
    ctx.fillRect(0, 0, w, height);
  }
  return { ctx, w, random, dark, mid, light, sun, ramp, dot, glow, background, a: recipe.first / 100, b: recipe.second / 100 };
}

/** 一次绘制专用的坐标、色板、参数及绘图工具。 */
type Scene = ReturnType<typeof scene>;

/** 叠加不同尺度的山脊起伏，逐层降低雾化程度，在近景长出针叶林。 */
function mountains(s: Scene, night: boolean) {
  const { ctx, w, random, dark, mid, light, ramp } = s;
  const layers = night ? 3 : 7;
  const valley = 0.24 + random() * 0.52;
  for (let i = 0; i < layers; i++) {
    const phase = random() * tau;
    const top = night ? 746 + i * 69 : 428 + i * 76 - s.a * 70;
    const amp = night ? 48 : 45 + s.a * 94;
    /** 谷口处保持开阔，坡面用不同频率刻出层次。 */
    function ridge(x: number) {
      const u = x / w;
      const wave = (n: number) => Math.sin(u * n + phase * Math.sqrt(n));
      return top + amp * (0.42 * wave(7) + 0.21 * wave(16) + 0.06 * wave(39) + 0.025 * wave(103)
        + 0.014 * wave(252) + 0.008 * wave(516) - (i / layers) * Math.abs(u - valley) * 2.3);
    }
    ctx.fillStyle = night ? ramp(top - 90, top + 120, [mid + "88", dark]) :
      ramp(top - 95, top + 170, [i < 3 ? mid : dark, i < 4 ? light : mid]);
    ctx.globalAlpha = night ? (0.5 + i * 0.25) : (0.24 + i * 0.124);
    ctx.beginPath();
    ctx.moveTo(0, height);
    for (let k = 0; k <= 1200; k++) {
      const x = w * k / 1200;
      ctx.lineTo(x, ridge(x));
    }
    ctx.lineTo(w, height);
    ctx.closePath();
    ctx.fill();
    ctx.globalAlpha = 1;
    if (!night && i < 5) {
      ctx.globalAlpha = s.b * 0.64;
      ctx.fillStyle = ramp(top - 70, top + 160, [light + "00", light, light + "00"]);
      ctx.fillRect(0, top - 70, w, 230);
      ctx.globalAlpha = 1;
    }
    if (!night && i >= 5) {
      ctx.fillStyle = dark;
      ctx.beginPath();
      for (let x = 0; x < w; x += 1 + random() * 4) {
        const y = ridge(x) + 5;
        const h = (i === 5 ? 13 : 43) * (0.2 + random() ** 2);
        ctx.moveTo(x - h * 0.18, y);
        ctx.lineTo(x, y - h);
        ctx.lineTo(x + h * 0.18, y);
      }
      ctx.fill();
    }
  }
}

/** 山间日出，日轮与飞鸟错开，背光让远山融入天空。 */
function landscape(s: Scene) {
  const { w, ctx, mid, light, sun, dark, random, dot, glow, background } = s;
  const x = w * (0.18 + random() * 0.64), y = 136 + random() * 157;
  background(mid, light, sun, light);
  glow(x, y, 480, sun + "b0");
  dot(x, y, 42 + random() * 49, sun);
  const flock = w * (x > w / 2 ? 0.25 : 0.67);
  ctx.strokeStyle = dark + "c0";
  for (let i = 0; i < 7; i++) {
    const px = flock + (random() - 0.5) * Math.min(185, w / 3), py = 213 + random() * 92;
    const r = 3 + random() * 8;
    ctx.lineWidth = 0.65 + r / 11;
    ctx.beginPath();
    ctx.moveTo(px - r, py - r * 0.44);
    ctx.quadraticCurveTo(px - r * 0.3, py - r * 0.47, px, py);
    ctx.quadraticCurveTo(px + r * 0.32, py - r * 0.56, px + r * 0.92, py - r * 0.63);
    ctx.stroke();
  }
  mountains(s, false);
}

/** 旋转椭圆光场，在相邻色之间留下柔和的过渡带。 */
function gradient(s: Scene) {
  const { ctx, w, random, mid, light, sun, dark, background, glow, a, b } = s;
  background(dark, mid, light);
  const colors = [light, sun, dark, mid];
  for (let i = 0; i < 5 + Math.round(b * 9); i++) {
    ctx.save();
    ctx.translate(w * random(), random() * height);
    ctx.rotate(random() * Math.PI);
    ctx.scale(1.6, 0.38 + random() * 0.58);
    glow(0, 0, (320 + a * 600) * (0.75 + random() * 0.5), colors[i % 4]);
    ctx.restore();
  }
}

/** 以连续的贝塞尔曲带构成丝绸褶皱，每条高光都跟随同一条弧线。 */
function fluid(s: Scene) {
  const { ctx, w, random, mid, light, sun, dark, ramp, background, a, b } = s;
  background(dark, mid, dark);
  if (random() > 0.5) { ctx.translate(w, 0); ctx.scale(-1, 1); }
  for (let i = 0; i < 5; i++) {
    const y = 112 + i * 180, shift = (random() - 0.5) * 440;
    const bend = (150 + a * 610) * (0.68 + random() * 0.58);
    const peak = w * (0.4 + random() * 0.42);
    const lines = 12 + Math.round(b * 58);
    for (let j = 0; j <= lines; j++) {
      const t = j / lines;
      ctx.beginPath();
      ctx.moveTo(-4, y + shift + t * 250);
      ctx.bezierCurveTo(w * 0.38, y + bend - t * 62, peak, y - bend + t * 400, w + 4, y - shift + t * 100);
      if (j === 0) {
        ctx.lineTo(w + 4, height + 100);
        ctx.lineTo(-4, height + 100);
        ctx.closePath();
        ctx.fillStyle = ramp(y - 175, y + 250, [mid, light, mid, dark, mid]);
        ctx.fill();
        ctx.save();
        ctx.clip();
        ctx.fillStyle = ramp(0, 0, [dark + "cc", mid + "40", sun + "66", light + "55", dark + "bb"], w);
        ctx.fillRect(0, 0, w, height);
        ctx.restore();
      } else {
        ctx.lineWidth = j === 1 ? 1.8 : 0.7;
        ctx.strokeStyle = j === 1 ? sun + "ca" : light + "59";
        ctx.stroke();
      }
    }
  }
}

/** 铺设远景星空，大颗星另加光晕和十字衍射。 */
function stars(s: Scene, count: number) {
  const { ctx, random, sun, dot, glow, w } = s;
  ctx.fillStyle = sun;
  for (let i = 0; i < count; i++) {
    const x = random() * w, y = random() * height;
    const r = 0.35 + random() ** 6 * 1.64;
    ctx.globalAlpha = 0.28 + random() * 0.72;
    dot(x, y, r, sun);
    if (i < 14) {
      glow(x, y, 15, sun + "a0");
      ctx.fillStyle = sun;
      ctx.fillRect(x - 7, y, 14, 0.7);
      ctx.fillRect(x, y - 7, 0.7, 14);
    }
  }
  ctx.globalAlpha = 1;
}

/** 两条对数螺臂共享倾角，稀疏星粒与云气围绕同一亮核。 */
function galaxy(s: Scene) {
  const { ctx, random, w, dark, mid, light, sun, glow, dot, background, a, b } = s;
  background(dark, mid, dark);
  ctx.fillStyle = dark + "c9";
  ctx.fillRect(0, 0, w, height);
  stars(s, 450 + b * 1300);
  ctx.translate(w * (0.36 + random() * 0.28), height * (0.35 + random() * 0.3));
  ctx.rotate((random() - 0.5) * 2.6);
  ctx.scale(1, 0.32 + a * 0.49);
  ctx.globalCompositeOperation = "screen";
  const phase = random() * tau;
  for (let i = 0; i < 2000 + b * 5800; i++) {
    const r = random() ** 1.42 * Math.min(750, w * 0.62);
    const theta = Math.log(1 + r / 65) * 3 + phase + Math.PI * (i % 2) + (random() - 0.5) * (0.2 + a);
    const x = Math.cos(theta) * r, y = Math.sin(theta) * r + (random() - 0.5) * 65;
    if (i < 280) glow(x, y, 25 + random() * 120, (i % 3 ? mid : light) + "21");
    dot(x, y, 0.2 + random() ** 4 * 1.65, (i % 4 ? light : sun) + "aa");
  }
  glow(0, 0, 158, sun);
}

/** 以同心圆、切片和线环拼贴几何海报，边缘允许出画。 */
function geometry(s: Scene) {
  const { ctx, w, dark, mid, light, sun, ramp, random, dot, background, a, b } = s;
  background(sun, light);
  const colors = [dark, light, mid, sun];
  for (let i = 0; i < 4 + Math.round(b * 10); i++) {
    const x = w * random(), y = height * random();
    const r = (0.32 + random() * 0.68) * (110 + 350 * a);
    ctx.save();
    ctx.translate(x, y);
    ctx.rotate(Math.floor(random() * 8) * Math.PI / 4);
    const color = colors[i % 4];
    if (i % 3 === 2) {
      ctx.strokeStyle = color;
      ctx.lineWidth = 1.85;
      for (let j = 1; j <= 17; j++) {
        ctx.beginPath();
        ctx.arc(0, 0, r * (0.32 + j / 25), 0, tau);
        ctx.stroke();
      }
    } else {
      dot(0, 0, r, ramp(-r, r, [color, colors[(i + 1) % 4]]));
      ctx.fillStyle = colors[(i + 2) % 4];
      ctx.beginPath();
      ctx.arc(0, 0, r, 0, Math.PI);
      ctx.fill();
    }
    ctx.restore();
  }
}

/** 起伏的光幕由渐隐的竖向光线组成，下沿沿山脊上方展开。 */
function aurora(s: Scene) {
  const { ctx, w, dark, mid, light, sun, random, ramp, background, glow, a, b } = s;
  background(dark, mid, dark);
  stars(s, 960);
  glow(w * 0.53, 690, 530, light + "52");
  ctx.globalCompositeOperation = "screen";
  for (let i = 0; i < 3; i++) {
    const phase = random() * tau, y = 321 + i * 112;
    const color = i === 1 ? sun : light;
    ctx.lineWidth = w / 430;
    // 光束向中心汇聚，画幅外也要延续光幕，避免两侧留下截断的直线。
    for (let j = -135; j <= 985; j++) {
      const t = j / 850, x = w * t;
      const base = y + 112 * Math.sin(5 * t + phase) + 43 * Math.cos(14 * t + phase) + 12 * Math.sin(36 * t);
      const start = base - (0.78 + Math.sin(19 * t) * 0.13 + random() * 0.13) * (150 + a * 540);
      ctx.globalAlpha = (0.12 + b * 0.58) * (0.3 + random() * 0.38 + Math.cos(t * 41 + phase) * 0.2);
      ctx.strokeStyle = ramp(start, base + 18, [color + "00", color + "25", color + "66", color, color + "00"]);
      ctx.beginPath();
      ctx.moveTo(x - (x - w / 2) * 0.22, start);
      ctx.lineTo(x, base + 18);
      ctx.stroke();
    }
  }
  ctx.globalAlpha = 1;
  ctx.globalCompositeOperation = "source-over";
  mountains(s, true);
}

/** 缩略图、预览和高清文件统一由参数重绘，避免放大低分辨率选片。 */
export async function paint(canvas: HTMLCanvasElement, recipe: Recipe, edge: number, signal?: AbortSignal) {
  const { width, height } = dimensions(recipe.frame, edge);
  canvas.width = width;
  canvas.height = height;
  const ctx = canvas.getContext("2d");
  if (!ctx || ctx.isContextLost?.()) throw new Error("画布内存不足，请降低分辨率");
  if (recipe.kind === "silk") {
    signal?.throwIfAborted();
    const { renderSilk } = await import("./silk.ts");
    return renderSilk(ctx, recipe, randomStream(recipe.seed), signal);
  }
  if (recipe.kind === "frost") return renderFrost(ctx, recipe, randomStream(recipe.seed), signal);
  if (recipe.kind === "glass") return glass(ctx, recipe, randomStream(recipe.seed), signal);
  ({ landscape, gradient, fluid, galaxy, geometry, aurora })[recipe.kind](scene(ctx, recipe));
}
