import type { Input } from "mediabunny";

/** 限制在横屏 1280×720 或竖屏 720×1280 内，保持偶数像素，避免放大小视频。 */
export function previewSettings(width: number, height: number, fps: number) {
  const fit = Math.min(1, 1280 / Math.max(width, height), 720 / Math.min(width, height));
  const even = (n: number) => Math.max(2, Math.round(n * fit / 2) * 2);
  return { width: even(width), height: even(height), frameRate: Math.min(24, fps) };
}

/** 浏览器本地生成六秒内的静音 H.264 短片。重新读取实际编码结果，不用原片参数登记预览。 */
export async function encodePreview(input: Input, width: number, height: number, fps: number) {
  if (typeof VideoEncoder === "undefined" || typeof VideoDecoder === "undefined") return;
  const { Conversion, Output, BufferTarget, Mp4OutputFormat, Quality, Input, BlobSource, MP4 } = await import("mediabunny");
  const target = new BufferTarget();
  const output = new Output({ format: new Mp4OutputFormat({ fastStart: "in-memory" }), target });
  const conversion = await Conversion.init({
    input, output, tracks: "primary", trim: { start: 0, end: 6 },
    video: { ...previewSettings(width, height, fps), fit: "contain", codec: "avc",
      quality: new Quality({ bitrate: 1_000_000 }), keyFrameInterval: 1, forceTranscode: true },
    audio: { discard: true },
  });
  if (!conversion.isValid) return;
  const timer = setTimeout(() => { void conversion.cancel(); }, 90_000);
  try {
    await conversion.execute();
  } finally { clearTimeout(timer); }
  if (!target.buffer?.byteLength || target.buffer.byteLength > 2 * 1024 * 1024) return;
  const blob = new Blob([target.buffer], { type: "video/mp4" });
  const probe = new Input({ source: new BlobSource(blob), formats: [MP4] });
  try {
    const video = await probe.getPrimaryVideoTrack();
    if (!video || await video.getCodec() !== "avc" || await probe.getPrimaryAudioTrack()) return;
    const duration_ms = Math.round(await probe.computeDuration() * 1000);
    const frame_rate = +(await video.computePacketStats(150)).averagePacketRate.toFixed(3);
    if (!(duration_ms > 0 && duration_ms <= 6100 && frame_rate > 0 && Number.isFinite(frame_rate))) return;
    return { blob, width: await video.getDisplayWidth(), height: await video.getDisplayHeight(), duration_ms, frame_rate };
  } finally { probe.dispose(); }
}
