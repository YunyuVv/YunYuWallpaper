import type { Recipe } from "./model.ts";

/** 控制灯带在曲面上的衰减，距离以高光的半宽为单位。 */
function falloff(distance: number) {
  return 1 / (1 + distance * distance);
}

/** 在扭曲的平面坐标中模拟透光曲面。各色槽分别控制底色、材质和两侧的反光。 */
export function glassPainter(recipe: Recipe, random: () => number, width: number, height: number) {
  const [base, body, cool, warm] = recipe.colors.map(hex =>
    [1, 3, 5].map(start => parseInt(hex.slice(start, start + 2), 16)));
  const phase = random() * Math.PI * 2, tilt = random() - 0.5, shift = random() - 0.5;
  const angle = -0.19 + tilt * 1.36;
  const cos = Math.cos(angle), sin = Math.sin(angle);
  const size = Math.min(width, height);
  const bend = 0.32 + recipe.first * 0.0042;
  const shine = 0.16 + recipe.second * 0.013;
  const folds = 2.26 + 0.55 * Math.cos(phase);

  /** 以整张图的像素中心取样，分块位置不参与随机数或坐标计算。 */
  return function paintRows(pixels: Uint8ClampedArray, start: number) {
    for (let index = 0; index < pixels.length; index += 4) {
      const x = ((index / 4) % width + 0.5 - width / 2) / size;
      const y = (Math.floor(index / 4 / width) + start + 0.5 - height / 2) / size;
      const u = x * cos + y * sin, v = y * cos - x * sin;
      const q = v * (0.83 + 0.44 * Math.sin(u * 3 + v * 1.4 + phase))
        + bend * Math.sin(2.5 * u + 0.4 + shift * 2) + 0.15 * Math.cos(3.8 * u + phase) + tilt * 0.24;
      const t = q * folds + 0.54;
      // 沿曲面交界两侧取样，减轻细边在缩略图上的锯齿。
      const samples = Math.abs(t - Math.round(t)) * size < 4 ? 4 : 1;
      let pigment = 0, left = 0, right = 0, gloss = 0;
      for (let k = 0; k < samples; k++) {
        const point = t + ((k + 0.5) / samples - 0.5) * 3.5 / size;
        const layer = Math.floor(point), d = point - layer;
        const side = 0.5 + 0.5 * Math.sin(u * 4.8 + phase + layer * 0.65);
        const glow = 0.096 + 0.904 * Math.sin(u * 2.8 + phase + layer * 0.75) ** 2;
        const light = falloff((d - 0.24 - side * 0.26) * 3.9);
        const lit = (1 - d) * 0.69 + light * 0.55;
        pigment += (0.13 + 0.53 * glow) * lit;
        left += glow * lit * (0.25 + 0.72 * light) * side;
        right += glow * lit * (0.56 * light + falloff(d * 7) * 0.77) * (1 - side);
        // 主轮廓与两道更细的内反射线拥有各自的衰减半径。
        const edge = falloff(d * 89) + 0.35 * falloff((1 - d) * 76);
        gloss += shine * glow * (197 * (edge + 0.26 * falloff(d * 12) + 0.3 * falloff((d - 0.95) * 53))
          + 99 * falloff((d - 0.017) * 254) + 42 * falloff((d - 0.042) * 190));
      }
      // 位置固定的细微抖动，避免深色渐变量化后产生色带。
      const hash = Math.imul(start * width + index / 4, 0x9e3779b1);
      const grain = (Math.imul(hash ^ (hash >>> 16), 0x7feb352d) >> 24) / 128;
      for (let channel = 0; channel < 3; channel++) {
        pixels[index + channel] = base[channel] + grain +
          (body[channel] * pigment + cool[channel] * left + warm[channel] * right + gloss) / samples;
      }
      pixels[index + 3] = 255;
    }
  };
}

/** 只分配一小段像素缓冲，高清导出逐段让出主线程，停止后不再绘制。 */
export async function glass(ctx: CanvasRenderingContext2D, recipe: Recipe, random: () => number, signal?: AbortSignal) {
  const { width, height } = ctx.canvas;
  const paintRows = glassPainter(recipe, random, width, height);
  const rows = Math.min(height, Math.ceil(320000 / width));
  const image = ctx.createImageData(width, rows);
  for (let y = 0; y < height; y += rows) {
    if (y > 0) await new Promise(resolve => setTimeout(resolve, 0));
    signal?.throwIfAborted();
    paintRows(image.data.subarray(0, Math.min(rows, height - y) * width * 4), y);
    ctx.putImageData(image, 0, y);
  }
}
