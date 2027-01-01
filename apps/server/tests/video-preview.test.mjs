import assert from "node:assert/strict";
import { test } from "node:test";
import { previewSettings, encodePreview } from "../src/app/admin/video-preview.ts";
import { asset, assetKey, isPublicKey } from "../src/lib/manifest.ts";

test("视频预览限制尺寸和帧率，不放大低分辨率输入", () => {
  assert.deepEqual(previewSettings(3840, 2160, 60), { width: 1280, height: 720, frameRate: 24 });
  assert.deepEqual(previewSettings(1080, 1920, 30), { width: 720, height: 1280, frameRate: 24 });
  assert.deepEqual(previewSettings(640, 360, 12), { width: 640, height: 360, frameRate: 12 });
  assert.equal(previewSettings(1501, 1501, 24).width, 720);
});

test("无 WebCodecs 时仍可上传原片，短预览使用独立公开资源键", async () => {
  if (typeof VideoEncoder === "undefined") assert.equal(await encodePreview({}, 640, 360, 24), undefined);
  const clip = asset.parse({ role: "video_preview", variant: "p720", target: "desktop", width: 1280, height: 720,
    duration_ms: 6000, frame_rate: 24, mime_type: "video/mp4", video_codec: "avc", size_bytes: 12345, sha256: "a".repeat(64) });
  const key = assetKey("green", clip);
  assert.ok(isPublicKey(key));
  assert.match(key, /\/video_preview\/p720-/);
  assert.notEqual(key, assetKey("green", { ...clip, role: "video" }));
});
