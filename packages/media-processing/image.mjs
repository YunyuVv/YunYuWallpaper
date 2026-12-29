/** 静态图的实际像素尺寸和发布规格。
 * @typedef {{role: "thumbnail" | "preview" | "image", width: number, height: number, variant: string}} ImageSpec
 */

/** 长边按档位限制，小图以自身大小收尾，竖图与非 16:9 图片不裁切。
 * @param {number} width
 * @param {number} height
 * @param {boolean} [includeOriginal] 单桶发布时保留超过 4K 的原始规格。
 * @returns {ImageSpec[]}
 */
export function imageSpecs(width, height, includeOriginal = false) {
  if (![width, height].every(n => Number.isSafeInteger(n) && n > 0)) throw new Error("图片尺寸无效");
  /** @type {ImageSpec[]} */
  const specs = [];
  const size = Math.max(width, height);
  for (const limit of [640, 1600, 1920, 2560, 3840]) {
    const ratio = Math.min(1, limit / size);
    const w = Math.max(1, Math.round(width * ratio));
    const h = Math.max(1, Math.round(height * ratio));
    specs.push({ role: limit === 640 ? "thumbnail" : limit === 1600 ? "preview" : "image",
      width: w, height: h, variant: w + "x" + h });
    if (limit >= 1920 && size <= limit) break;
  }
  if (includeOriginal && size > 3840) specs.push({ role: "image", width, height, variant: width + "x" + height });
  return specs;
}

/** 从缩略图的最高频色块提取平均颜色，兼容 Canvas RGBA 和离线 RGB。
 * @param {Uint8ClampedArray | Uint8Array} pixels
 * @param {3 | 4} channels
 */
export function dominantColor(pixels, channels) {
  const bins = new Map();
  let best = [0, 0, 0, 0];
  for (let i = 0; i < pixels.length; i += channels * 8) {
    const key = (pixels[i] >> 5) * 64 + (pixels[i + 1] >> 5) * 8 + (pixels[i + 2] >> 5);
    const bin = bins.get(key) ?? [0, 0, 0, 0];
    bin[0]++;
    for (let j = 1; j < 4; j++) bin[j] += pixels[i + j - 1];
    bins.set(key, bin);
    if (bin[0] > best[0]) best = bin;
  }
  return "#" + best.slice(1).map(n => Math.round(n / best[0]).toString(16).padStart(2, "0")).join("");
}

/** 生成紧凑且符合 slug 约束的默认值，用户也可在首次提交前指定标识。 */
export function imageSlug() {
  return crypto.randomUUID().replaceAll("-", "").slice(0, 20);
}
