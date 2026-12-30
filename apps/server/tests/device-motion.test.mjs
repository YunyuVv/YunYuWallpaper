import assert from "node:assert/strict";
import { test } from "node:test";
import { foldTimeline, screenPreview, transitionDevice, visibleFrame } from "../src/app/(web)/device-motion.ts";

test("本机预览保留宽高比，触摸设备按短边识别，缺少尺寸时回退", () => {
  assert.deepEqual(screenPreview(3440, 1440, 0), {
    device: "monitor", width: 3440, height: 1440, ratio: 3440 / 1440,
  });
  assert.equal(screenPreview(1024, 1366, 5).device, "tablet");
  assert.equal(screenPreview(844, 390, 5).device, "phone");
  assert.equal(screenPreview(390, 844, 5).ratio, 390 / 844);
  for (const invalid of [0, -1, Infinity, NaN]) {
    assert.equal(screenPreview(invalid, 800, 0), null);
    assert.equal(screenPreview(1280, invalid, 1), null);
  }
});

test("双折叠一扇完整展开，三折叠两扇依次接力并在结束前重叠", () => {
  const duo = foldTimeline(2);
  const tri = foldTimeline(3);
  assert.ok(duo.close < duo.start);
  assert.equal(duo.start + duo.left, duo.total);
  assert.ok(tri.start < tri.right && tri.right < tri.start + tri.left);
  assert.ok(tri.start + tri.left < tri.total);
  assert.ok(tri.total > duo.total);
});

/** 在独立测试进程中记录浏览器收到的关键帧和取消操作，不模拟浏览器的插值算法。 */
function scene(t, count) {
  const animations = [];
  globalThis.getComputedStyle = element => element.style;
  t.after(() => { delete globalThis.getComputedStyle; });
  /** 提供屏幕和面板在视口内的位置，横向模拟已经部分展开的面板。 */
  function layer(left, width) {
    return {
      style: { opacity: "0", visibility: "visible", borderRadius: "12px", borderTopLeftRadius: "12px" },
      getBoundingClientRect: () => ({ left, top: 140, right: left + width, bottom: 440, width, height: 300 }),
      querySelector() { return this; },
      animate(frames, options) {
        const entry = { frames, options, cancel() { this.cancelled = true; } };
        animations.push(entry);
        return entry;
      },
    };
  }
  const frame = layer(60, 600);
  frame.parentElement = { getBoundingClientRect: () => ({ left: 20, top: 40 }) };
  const children = Array.from({ length: count }, (_, i) => layer(160 + i * 100, 100));
  const book = { ...layer(60, 600), children, childElementCount: count,
    firstElementChild: children[0], lastElementChild: children.at(-1) };
  return { frame, book, animations };
}

test("动画被打断时按当前可见面板的并集继续过渡，收拢时按封面测量", t => {
  const { frame, book } = scene(t, 3);
  const partial = visibleFrame(frame, book);
  assert.deepEqual(partial, { left: "290px", top: "250px", width: "300px", height: "300px", borderRadius: "12px" });
  book.style.visibility = "hidden";
  assert.equal(visibleFrame(frame, book).width, "600px");
});

for (const count of [2, 3]) {
  test(count + " 扇屏幕先缩为一扇，收尾恢复整屏，取消时释放全部动画及回调", t => {
    const { frame, book, animations } = scene(t, count);
    const cancel = transitionDevice(frame, null, book, () => assert.fail("旧回调不得继续执行"));
    const cover = animations.find(animation => animation.onfinish);
    assert.equal(cover.frames[1].width, 600 / count + "px");
    assert.equal(cover.frames.at(-1).width, "600px");
    assert.equal(cover.frames.at(-1).opacity, 1);
    const wings = animations.filter(animation => animation.frames[0].transform?.includes("rotateY"));
    assert.equal(wings.length, count - 1);
    assert.ok(wings.every(wing => wing.options.duration + wing.options.delay <= cover.options.duration));
    cancel();
    assert.ok(animations.every(animation => animation.cancelled && !animation.onfinish));
  });
}
