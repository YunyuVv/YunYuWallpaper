/** 同一批候选共享色板和画幅，用小幅明度图比较轮廓，避免保留完整缩略图。 */
export type Sample = {
  luma: Float32Array;
  mean: number;
  contrast: number;
  density: number;
  reason: string;
};

/** 从显示色值估算亮度，区分有层次的深浅配色和大面积死黑、过曝。 */
export function measure(data: Uint8ClampedArray, width: number): Sample {
  const luma = new Float32Array(data.length / 4);
  let sum = 0, squares = 0, dark = 0, bright = 0, edges = 0;
  for (let i = 0; i < luma.length; i++) {
    const j = i * 4;
    const value = .2126 * data[j] + .7152 * data[j + 1] + .0722 * data[j + 2];
    luma[i] = value;
    sum += value;
    squares += value * value;
    if (value < 12) dark++;
    if (value > 246) bright++;
    // 比较连续三点的斜率变化，让平滑渐变和宽光带不被误判成密集纹理。
    if ((i % width >= 2 && Math.abs(value - 2 * luma[i - 1] + luma[i - 2]) > 14) ||
        (i >= 2 * width && Math.abs(value - 2 * luma[i - width] + luma[i - 2 * width]) > 14)) edges++;
  }
  const mean = sum / luma.length;
  const contrast = Math.sqrt(Math.max(0, squares / luma.length - mean * mean));
  const density = edges / luma.length;
  const reason = mean > 236 || bright > luma.length * .3 ? "过曝"
    : mean < 22 || dark > luma.length * .36 ? "过暗"
    : density > .25 ? "过密" : "";
  return { luma, mean, contrast, density, reason };
}

/** 同时比较形状相关性和亮度差，避免把同色系、构图不同的画面归为一张。 */
function similar(a: Sample, b: Sample) {
  if (Math.abs(a.mean - b.mean) > 24) return false;
  let covariance = 0, delta = 0;
  for (let i = 0; i < a.luma.length; i++) {
    covariance += (a.luma[i] - a.mean) * (b.luma[i] - b.mean);
    delta += Math.abs(a.luma[i] - b.luma[i]);
  }
  const n = a.luma.length;
  return delta < n * 4 || (delta < n * 19 && covariance > n * .83 * a.contrast * b.contrast);
}

/** 各构图独立选片，优先保留层次清楚且线条较少的作品，结果用原序号返回。 */
export function review(samples: (Sample | null)[], compositions: number[]) {
  const reasons = samples.map(sample => sample?.reason ?? "预览失败");
  const order = samples.flatMap((sample, index) => sample && !sample.reason
    ? [{ index, sample, score: Math.min(36, sample.contrast) - 65 * sample.density }] : []);
  const kept: typeof order = [];
  for (const item of order.sort((a, b) => b.score - a.score || a.index - b.index)) {
    // 背光相近的不同构图也可能高度相关，只在同一构图内去重。
    const match = kept.find(other => compositions[item.index] === compositions[other.index] &&
      similar(item.sample, other.sample));
    if (match) reasons[item.index] = "近似 " + String(match.index + 1).padStart(2, "0");
    else kept.push(item);
  }
  // 每种构图从去重后的候选里取前约三分之一。候补仍在完整列表，不改动手选。
  for (const shape of new Set(compositions)) {
    const group = kept.filter(item => compositions[item.index] === shape);
    for (const item of group.slice(Math.ceil(group.length / 3))) reasons[item.index] = "候补";
  }
  return reasons;
}

/** 仅在浏览器对已绘制的底片采样，不另开 WebGL 上下文，也不读取高清导出画布。 */
export function samplePreview(canvas: HTMLCanvasElement) {
  const small = document.createElement("canvas");
  small.width = 96;
  small.height = 64;
  const ctx = small.getContext("2d");
  if (!ctx) return null;
  ctx.imageSmoothingQuality = "high";
  ctx.drawImage(canvas, 0, 0, small.width, small.height);
  return measure(ctx.getImageData(0, 0, small.width, small.height).data, small.width);
}
