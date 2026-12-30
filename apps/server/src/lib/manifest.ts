import { z } from "zod";

/** 本地发布工具和服务端共用规格，避免把用户提供的路径直接拼入对象键。 */
export const slug = z.string().max(80).regex(/^[a-z0-9]+(?:-[a-z0-9]+)*$/);
export const target = z.enum(["desktop", "phone", "tablet"]);
export const mediaTypes = {
  jpg: "image/jpeg", png: "image/png", webp: "image/webp", avif: "image/avif", heic: "image/heic",
  mp4: "video/mp4", webm: "video/webm", mov: "video/quicktime",
} as const;

const positive = z.int().positive();
export const file = z.strictObject({
  mime_type: z.enum(Object.values(mediaTypes)),
  size_bytes: positive,
  sha256: z.string().regex(/^[0-9a-f]{64}$/),
});
export const asset = file.extend({
  target,
  role: z.enum(["thumbnail", "preview", "image", "video", "video_preview", "video_cover"]),
  variant: slug,
  width: positive.max(65535),
  height: positive.max(65535),
  duration_ms: positive.optional(),
  video_codec: z.string().trim().min(1).max(64).optional(),
  frame_rate: z.number().positive().optional(),
}).refine(a => {
  const video = a.role === "video" || a.role === "video_preview";
  const fields = [a.duration_ms, a.video_codec, a.frame_rate];
  return video === a.mime_type.startsWith("video/") &&
    fields.every(value => (value !== undefined) === video);
}, "视频用途、文件类型和视频元数据必须一致");

/** 共用完整清单与单设备追加的规格约束，防止跨设备拼接封面和成品。 */
const assetList = z.array(asset).min(2).max(40).refine(assets => {
  const unique = new Set(assets.map(a => [a.target, a.role, a.variant].join("/")));
  return unique.size === assets.length && [...new Set(assets.map(a => a.target))].every(device => {
    const group = assets.filter(a => a.target === device);
    return group.filter(a => a.role === "thumbnail").length === 1 &&
      group.some(a => a.role === "image" || a.role === "video");
  });
}, "资源规格不能重复，每个终端都需要一张缩略图和至少一份图片或视频成品");

/** 一个清单描述整件作品，每个列出的终端都要有唯一缩略图和至少一份成品。 */
export const manifest = z.strictObject({
  slug,
  title: z.string().trim().min(1).max(160),
  category: z.strictObject({ slug, name: z.string().trim().min(1).max(80) }),
  source_type: z.enum(["ai", "original", "bing", "pexels", "other"]),
  dominant_color: z.string().regex(/^#[0-9a-fA-F]{6}$/).optional(),
  description: z.string().max(2000).optional(),
  attribution: z.string().max(500).optional(),
  source_url: z.url({ protocol: /^https?$/ }).max(2048).optional(),
  original: file,
  assets: assetList,
});

/** 追加时仅接受一个设备的静态文件，不允许同时修改作品资料或上下架。 */
export const targetImages = z.strictObject({
  target, original: file.refine(f => f.mime_type.startsWith("image/")), assets: assetList,
}).refine(input => input.assets.every(a => a.target === input.target &&
  ["thumbnail", "preview", "image"].includes(a.role)), "只允许指定设备的静态图片");

/** 已通过发布约束的完整作品。 */
export type Manifest = z.infer<typeof manifest>;

/** 用受支持的 MIME 类型确定扩展名，避免上传者提供路径。 */
export function extension(type: string) {
  const ext = Object.entries(mediaTypes).find(([, mime]) => mime === type)?.[0];
  if (!ext) throw new Error("文件类型不支持");
  return ext;
}

/** 图片母版按版本保留，老作品和视频仍可按原有键定位。 */
export function originalKey(id: string, original?: Manifest["original"]) {
  if (!original?.mime_type.startsWith("image/")) return `originals/${id}`;
  return `originals/${id}/${original.sha256.slice(0, 16)}.${extension(original.mime_type)}`;
}

/** 新图按像素规格及短摘要分发。旧清单和视频原有命名保留，摘要校验始终用完整值。 */
export function assetKey(id: string, item: Manifest["assets"][number], original?: Manifest["original"]) {
  if (process.env.R2_BUCKET && original && (item.role === "image" || item.role === "video") &&
      item.sha256 === original.sha256 && item.mime_type === original.mime_type && item.size_bytes === original.size_bytes) {
    return originalKey(id, original);
  }
  const compact = ["image", "thumbnail", "preview"].includes(item.role) &&
    item.variant === item.width + "x" + item.height;
  const hash = compact ? item.sha256.slice(0, 16) : item.sha256;
  // 单桶只向 CDN 开放两个目录，其他规格始终走签名下载。
  const prefix = !process.env.R2_BUCKET ? "wallpapers" : item.role === "thumbnail" ? "thumbnails" :
    ["preview", "video_preview", "video_cover"].includes(item.role) ? "previews" : "downloads";
  return `${prefix}/${id}/${item.target}/${item.role}/${item.variant}-${hash}.${extension(item.mime_type)}`;
}

/** 公开路径允许视频用途中的下划线，严格排除母版前缀和路径跳转。 */
export function isPublicKey(key: string) {
  if (process.env.R2_BUCKET) return /^(thumbnails|previews)\/[a-z0-9_/-]+\.[a-z0-9]+$/.test(key);
  return /^wallpapers\/[a-z0-9_/-]+\.[a-z0-9]+$/.test(key);
}
