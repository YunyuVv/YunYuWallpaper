import { encodePreview } from "./video-preview";
import { dominantColor, imageSlug, imageSpecs } from "../../../../../packages/media-processing/image.mjs";
import { request } from "./shared";
import type { Manifest } from "@/lib/manifest";

/** 每次上传只制作选中设备的规格。 */
type Resource = Manifest["assets"][number];
/** 保留二进制与登记元数据的对应关系，重试时复用同一作品标识。 */
export type Prepared = { singleBucket: boolean; slug: string; original: Manifest["original"]; color: string;
  resources: { blob: Blob; meta: Resource }[] };

/** 文件在本机完成摘要计算，不依赖第三方处理服务。 */
async function describe(blob: Blob) {
  const hash = await crypto.subtle.digest("SHA-256", await blob.arrayBuffer());
  const sha256 = Array.from(new Uint8Array(hash), b => b.toString(16).padStart(2, "0")).join("");
  return { sha256, size_bytes: blob.size, mime_type: blob.type as Resource["mime_type"] };
}

/** 按长边等比生成 JPEG，透明区域铺白，不放大小图。 */
async function render(source: CanvasImageSource, width: number, height: number, limit: number, role: Resource["role"]) {
  const scale = Math.min(1, limit / Math.max(width, height));
  const canvas = document.createElement("canvas");
  canvas.width = Math.max(1, Math.round(width * scale));
  canvas.height = Math.max(1, Math.round(height * scale));
  const ctx = canvas.getContext("2d")!;
  ctx.fillStyle = "#fff";
  ctx.fillRect(0, 0, canvas.width, canvas.height);
  ctx.imageSmoothingQuality = "high";
  ctx.drawImage(source, 0, 0, canvas.width, canvas.height);
  const color = role === "thumbnail" ? dominantColor(ctx.getImageData(0, 0, canvas.width, canvas.height).data, 4) : "";
  const blob = await new Promise<Blob>((resolve, reject) => canvas.toBlob(
    b => b ? resolve(b) : reject(new Error("图片生成失败")), "image/jpeg", role === "image" ? 0.95 : 0.86));
  const meta: Resource = { ...await describe(blob), target: "desktop", variant: "w" + canvas.width,
    width: canvas.width, height: canvas.height, role };
  canvas.width = 0;
  return { blob, meta, color };
}

/** 新上传和旧视频补片复用编码与成品检查，始终以压缩后的实际规格登记。 */
async function makePreview(input: import("mediabunny").Input, width: number, height: number, fps: number) {
  const clip = await encodePreview(input, width, height, fps);
  if (!clip) return;
  const { blob, ...spec } = clip;
  const meta: Resource = { ...await describe(blob), ...spec, role: "video_preview",
    target: "desktop", variant: "p720", video_codec: "avc" };
  return { blob, meta };
}

/** 只读取管理员选择的原片，摘要匹配后再编码。上传流程不发送原片或重新生成封面。 */
export async function prepareExistingPreview(file: File, videos: Resource[]) {
  if (!videos.some(a => a.size_bytes === file.size)) throw new Error("请选择该作品的原视频文件");
  const hash = (await describe(file)).sha256;
  const source = videos.find(a => a.sha256 === hash);
  if (!source?.frame_rate) throw new Error("所选文件与原视频不一致");
  const { Input, BlobSource, MP4, WEBM, QTFF } = await import("mediabunny");
  const input = new Input({ source: new BlobSource(file), formats: [MP4, WEBM, QTFF] });
  try {
    const clip = await makePreview(input, source.width, source.height, source.frame_rate);
    if (!clip) throw new Error("当前浏览器无法生成预览片，请检查视频编码支持");
    return { ...clip, hash };
  } finally { input.dispose(); }
}

/** 仅在选择视频时加载容器解析器，读取真实轨道参数并截取静态封面。 */
async function processVideo(file: File, original: Manifest["original"]) {
  const { Input, BlobSource, MP4, WEBM, QTFF } = await import("mediabunny");
  const input = new Input({ source: new BlobSource(file), formats: [MP4, WEBM, QTFF] });
  const video = document.createElement("video");
  const url = URL.createObjectURL(file);
  try {
    const track = await input.getPrimaryVideoTrack();
    const codec = await track?.getCodec();
    if (!track || !codec) throw new Error("无法识别视频编码");
    const duration = await input.computeDuration();
    const fps = (await track.computePacketStats(150)).averagePacketRate;
    if (!(duration > 0 && fps > 0 && Number.isFinite(duration + fps))) throw new Error("视频时长或帧率无效");
    const width = await track.getDisplayWidth(), height = await track.getDisplayHeight();
    await new Promise<void>((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error("读取视频超时")), 15000);
      video.onloadedmetadata = () => { video.currentTime = Math.min(1, duration * 0.25); };
      video.onseeked = () => { clearTimeout(timer); resolve(); };
      video.onerror = () => { clearTimeout(timer); reject(new Error("浏览器无法解码此视频")); };
      video.muted = true;
      video.src = url;
    });
    const thumb = await render(video, width, height, 640, "thumbnail");
    const cover = await render(video, width, height, 1600, "video_cover");
    const meta: Resource = { ...original, target: "desktop", role: "video", variant: "original", width, height,
      duration_ms: Math.max(1, Math.round(duration * 1000)), video_codec: codec, frame_rate: +fps.toFixed(3) };
    const resources: Prepared["resources"] = [thumb, cover];
    // 缺少硬件编码、格式不兼容或预览超时时仍允许上传原片和封面，编辑器明确提示降级。
    const clip = await makePreview(input, width, height, fps).catch(() => undefined);
    if (clip) resources.push(clip);
    resources.push({ blob: file, meta });
    return { color: thumb.color, resources };
  } finally {
    input.dispose();
    video.removeAttribute("src");
    video.load();
    URL.revokeObjectURL(url);
  }
}

/** 单件和队列共用文件限制，批量处理仅接受静态图。 */
function validate(file: File) {
  if (!file.size || file.size > 32 * 1024 * 1024) throw new Error("请选择 32 MiB 以内的非空文件");
  if (!/^(image\/(jpeg|webp|png|avif)|video\/(mp4|webm|quicktime))$/.test(file.type)) throw new Error("不支持此格式");
  if (!crypto.subtle) throw new Error("请使用 HTTPS 或本机地址");
}

/** 队列只常驻原始文件引用、摘要和小缩略图，提交时才逐件编码其余分辨率。 */
export async function inspectImage(file: File) {
  validate(file);
  if (!file.type.startsWith("image/")) throw new Error("批量上传仅支持静态图片");
  const original = await describe(file);
  const image = await createImageBitmap(file).catch(() => { throw new Error("无法读取图片"); });
  try {
    const thumb = await render(image, image.width, image.height, 640, "thumbnail");
    thumb.meta.variant = thumb.meta.width + "x" + thumb.meta.height;
    return { original, thumb, width: image.width, height: image.height };
  } finally { image.close(); }
}

/** 预检结果与当前文件固定配对，失败重试沿用同一作品标识和对象键。 */
export type Inspection = Awaited<ReturnType<typeof inspectImage>>;

/** 选择文件只在本地预处理，保存后才开始上传。 */
export async function prepare(file: File, singleBucket: boolean, checked?: Inspection, id?: string): Promise<Prepared> {
  validate(file);
  const slug = id ?? (file.type.startsWith("video/") ? crypto.randomUUID() : imageSlug());
  const original = checked?.original ?? await describe(file);
  if (file.type.startsWith("video/")) return { singleBucket, slug, original, ...await processVideo(file, original) };
  const image = await createImageBitmap(file);
  try {
    const resources: Prepared["resources"] = [];
    let color = "";
    // 串行编码并及时释放画布，避免同时保留多张 4K 位图。
    const specs = imageSpecs(image.width, image.height, singleBucket);
    for (const spec of specs) {
      if (singleBucket && spec.role === "image" && spec.width === image.width && spec.height === image.height) {
        resources.push({ blob: file, meta: { ...original, ...spec, target: "desktop" } });
        continue;
      }
      const result = checked && spec.role === "thumbnail" ? checked.thumb : await render(image, spec.width, spec.height, Math.max(spec.width, spec.height), spec.role);
      result.meta.variant = spec.variant;
      resources.push({ blob: result.blob, meta: result.meta });
      if (result.color) color = result.color;
    }
    return { singleBucket, slug, original, color, resources };
  } finally { image.close(); }
}

/** 先传母版再传分发文件，按实际完成的文件数报告进度，全部成功后才提交数据库登记。 */
export async function transfer(file: File, data: Prepared, slug: string, target: Resource["target"],
  progress: (finished: number, total: number) => void, signal?: AbortSignal) {
  const assets = data.resources.map(r => ({ ...r.meta, target }));
  const files = [{ meta: data.original, blob: file }, ...data.resources
    .map((r, i) => ({ blob: r.blob, meta: assets[i] })).filter(r => !data.singleBucket || r.blob !== file)];
  for (const [i, part] of files.entries()) {
    progress(i, files.length);
    await request("upload", "PUT", { id: slug, meta: part.meta }, part.blob, signal);
  }
  progress(files.length, files.length);
  return { slug, assets, original: data.original, dominant_color: data.color };
}
