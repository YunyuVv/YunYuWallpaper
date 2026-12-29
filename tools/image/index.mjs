import { execFileSync } from "node:child_process";
import { mkdir, writeFile } from "node:fs/promises";
import { join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { dominantColor, imageSpecs, imageSlug } from "../../packages/media-processing/image.mjs";
import { prepare } from "../publish/index.mjs";

/** 仅解码首帧，先按 EXIF 方向旋转，使用本机 FFmpeg 生成静态分发图。 */
function frame(path, args) {
  return execFileSync("ffmpeg", ["-nostdin", "-v", "error", "-n", "-protocol_whitelist", "file",
    "-i", path, "-frames:v", "1", ...args], { maxBuffer: 4 * 1024 * 1024 });
}

/** 从原图逐档缩放并铺白透明区域，输出独立目录，拒绝覆盖已有文件。 */
export async function generate(input, directory, slug, title, category, name, source = "ai", target = "desktop",
  singleBucket = Boolean(process.env.R2_BUCKET)) {
  const original = resolve(input);
  const output = resolve(directory);
  const info = JSON.parse(execFileSync("ffprobe", ["-v", "error", "-protocol_whitelist", "file",
    "-select_streams", "v:0", "-show_entries", "stream=width,height,codec_name:stream_side_data=rotation",
    "-of", "json", original])).streams[0];
  if (!info || !["png", "mjpeg", "webp", "av1", "hevc"].includes(info.codec_name) ||
      !/\.(png|jpe?g|webp|avif|heic)$/i.test(original)) throw new Error("请选择静态图片");
  // 由解码器给出旋转后的实际尺寸，避免竖向 JPEG 的 EXIF 方向与原始尺寸不一致。
  const header = frame(original, ["-c:v", "wrapped_avframe",
    "-f", "framehash", "pipe:1"]).toString().match(/#dimensions\s+0:\s+(\d+)x(\d+)/);
  if (!header) throw new Error("无法读取图片方向");
  const specs = imageSpecs(Number(header[1]), Number(header[2]), singleBucket);
  await mkdir(output);
  let dominant_color;
  const assets = [];
  for (const { role, width, height, variant } of specs) {
    if (singleBucket && role === "image" && width === +header[1] && height === +header[2]) {
      assets.push({ target, role, variant, path: relative(output, original) });
      continue;
    }
    const path = role + "-" + variant + ".jpg";
    const file = join(output, path);
    const filter = "format=rgba,split=2[fg][bg];[bg]lutrgb=r=255:g=255:b=255:a=255[white];" +
      "[white][fg]overlay=format=rgb,scale=" + width + ":" + height + ":flags=lanczos,setsar=1,format=yuvj444p";
    frame(original, ["-filter_complex", filter, "-map_metadata", "-1", "-q:v", role === "image" ? "2" : "4", file]);
    if (role === "thumbnail") {
      dominant_color = dominantColor(frame(file, ["-pix_fmt", "rgb24", "-f", "rawvideo", "pipe:1"]), 3);
    }
    assets.push({ target, role, variant, path });
  }
  const manifest = join(output, "manifest.json");
  const data = { slug: slug === "-" ? imageSlug() : slug, title, category: { slug: category, name },
    source_type: source, dominant_color, original: relative(output, original), assets };
  await writeFile(manifest, JSON.stringify(data, null, 2) + "\n", { flag: "wx" });
  // 用发布工具再次核对实际编码和尺寸，并计算完整 SHA-256。
  const { item } = await prepare(manifest);
  if (item.assets.some(a => a.variant !== a.width + "x" + a.height)) throw new Error("输出尺寸与规格不符");
  return { manifest, item };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const args = process.argv.slice(2);
  if (args.length < 6 || args.length > 8) throw new Error("用法 node tools/image/index.mjs 原图 新目录 slug 标题 分类slug 分类名 [来源] [设备]");
  console.log(JSON.stringify(await generate(...args), null, 2));
}
