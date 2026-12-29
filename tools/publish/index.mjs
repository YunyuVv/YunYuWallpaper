import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { createReadStream, openAsBlob } from "node:fs";
import { readFile } from "node:fs/promises";
import { dirname, extname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { assetKey, manifest, mediaTypes, originalKey } from "../../apps/server/src/lib/manifest.ts";
import { r2Client } from "../../apps/server/src/lib/r2.ts";

/** 逐块计算摘要，尺寸、时长和帧率只从本地媒体流读取。 */
async function inspect(path, original) {
  const ext = extname(path).slice(1).toLowerCase();
  const mime_type = mediaTypes[ext === "jpeg" ? "jpg" : ext];
  if (!mime_type) throw new Error(`不支持的文件格式 ${ext}`);
  const result = JSON.parse(execFileSync("ffprobe", [
    "-v", "error", "-protocol_whitelist", "file", "-select_streams", "v:0",
    "-show_entries", "stream=codec_name,width,height,avg_frame_rate:format=duration,format_name",
    "-of", "json", path,
  ], { encoding: "utf8" }));
  const stream = result.streams[0];
  if (!stream) throw new Error(`文件缺少图像或视频流 ${path}`);
  const video = mime_type.startsWith("video/");
  const codecs = { jpg: "mjpeg", jpeg: "mjpeg", png: "png", webp: "webp", avif: "av1", heic: "hevc" };
  const formats = result.format.format_name.split(",");
  if (video ? !formats.includes(ext) : codecs[ext] !== stream.codec_name) {
    throw new Error(`扩展名与实际格式不符 ${path}`);
  }
  const hash = createHash("sha256");
  let size_bytes = 0;
  for await (const chunk of createReadStream(path)) {
    hash.update(chunk);
    size_bytes += chunk.length;
  }
  const meta = { mime_type, size_bytes, sha256: hash.digest("hex") };
  if (original) return meta;
  const dimensions = { ...meta, width: stream.width, height: stream.height };
  if (!video) return dimensions;
  const [num, den] = stream.avg_frame_rate.split("/").map(Number);
  return { ...dimensions, duration_ms: Math.round(Number(result.format.duration) * 1000),
    frame_rate: num / den, video_codec: stream.codec_name };
}

/** 全部文件先检查再写入，路径相对于清单解析，禁止将本地路径发给服务端。 */
export async function prepare(filename) {
  const { original, assets, ...work } = JSON.parse(await readFile(filename, "utf8"));
  const source = resolve(dirname(filename), original);
  const files = [];
  const specs = [];
  for (const { path, ...spec } of assets) {
    const file = resolve(dirname(filename), path);
    files.push(file);
    specs.push({ ...spec, ...await inspect(file, false) });
  }
  const item = manifest.parse({ ...work, original: await inspect(source, true), assets: specs });
  const master = originalKey(item.slug, item.original);
  return { item, uploads: [
    { path: source, key: master, privateFile: true, meta: item.original },
    ...item.assets.map((meta, i) => ({ path: files[i], key: assetKey(item.slug, meta, item.original), privateFile: false, meta }))
      .filter(upload => upload.key !== master),
  ] };
}

/** 本地开发只连接与 Next.js 相同的模拟桶，显式禁用远程绑定。 */
async function localUpload(uploads) {
  const { getPlatformProxy } = await import("wrangler");
  const server = fileURLToPath(new URL("../../apps/server/", import.meta.url));
  const proxy = await getPlatformProxy({
    configPath: resolve(server, "wrangler.jsonc"), remoteBindings: false, envFiles: [],
    persist: { path: process.env.WALLPAPER_LOCAL_STATE || resolve(server, ".wrangler/state/v3") },
  });
  try {
    for (const { path, key, privateFile, meta } of uploads) {
      const bucket = privateFile ? proxy.env.ORIGINALS : proxy.env.PUBLIC_MEDIA;
      const existing = await bucket.head(key);
      if (existing) {
        if (existing.customMetadata?.sha256 !== meta.sha256) throw new Error("已有对象与当前文件不符");
        continue;
      }
      const blob = await openAsBlob(path);
      // Wrangler 的本地代理无法透传 Node 文件流长度，逐个读取测试文件。
      await bucket.put(key, await blob.arrayBuffer(), {
        sha256: meta.sha256, onlyIf: { etagDoesNotMatch: "*" },
        httpMetadata: { contentType: meta.mime_type }, customMetadata: { sha256: meta.sha256 },
      });
    }
  } finally {
    await proxy.dispose();
  }
}

/** 只有显式选择远程模式才使用 S3 接口，条件写防止覆盖同名母版。 */
async function remoteUpload(uploads) {
  const client = r2Client();
  for (const { path, key, privateFile, meta } of uploads) {
    const head = await client.request(privateFile, key, { method: "HEAD" });
    if (head.ok) {
      if (head.headers.get("x-amz-meta-sha256") !== meta.sha256) throw new Error("已有对象与当前文件不符");
      continue;
    }
    if (head.status !== 404) throw new Error(`R2 检查失败 ${head.status}`);
    const result = await client.request(privateFile, key, {
      method: "PUT", body: await openAsBlob(path),
      headers: { "Content-Type": meta.mime_type, "If-None-Match": "*",
        "x-amz-content-sha256": meta.sha256, "x-amz-meta-sha256": meta.sha256 },
    });
    if (!result.ok) throw new Error(`R2 上传失败 ${result.status}`);
  }
}

/** 未选择执行模式时只打印清单，发布时禁止重定向和明文远程传递令牌。 */
async function main() {
  const [, , filename, mode = "--dry-run", ...extra] = process.argv;
  if (!filename || extra.length || !["--dry-run", "--local", "--remote"].includes(mode)) {
    throw new Error("用法 node tools/publish/index.mjs 清单.json [--dry-run|--local|--remote]");
  }
  if (mode === "--local" && process.env.R2_BUCKET) throw new Error("本地双桶发布请取消 R2_BUCKET");
  const { item, uploads } = await prepare(filename);
  if (mode === "--dry-run") return console.log(JSON.stringify(item, null, 2));
  const token = process.env.PUBLISH_TOKEN;
  if (!token || token.length < 32) throw new Error("需要至少 32 个字符的 PUBLISH_TOKEN");
  const local = mode === "--local";
  const url = new URL("/api/v1/admin/wallpapers", process.env.PUBLISH_SERVER || "http://127.0.0.1:16666");
  if (local ? !["localhost", "127.0.0.1"].includes(url.hostname) : url.protocol !== "https:") {
    throw new Error("本地发布只能访问回环地址，远程发布需要 HTTPS");
  }
  if (local) await localUpload(uploads);
  else await remoteUpload(uploads);
  const response = await fetch(url, { method: "POST", redirect: "error",
    headers: { Authorization: "Bearer " + token, "Content-Type": "application/json" },
    body: JSON.stringify(item) });
  if (!response.ok) throw new Error(`发布失败 ${response.status} ${await response.text()}`);
  console.log(await response.json());
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  main().catch(error => {
    console.error(error.message);
    process.exitCode = 1;
  });
}
