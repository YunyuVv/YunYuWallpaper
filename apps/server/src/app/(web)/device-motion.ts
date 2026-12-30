/** 仅用浏览器提供的 CSS 像素计算比例，不推算面板的物理分辨率。 */
export function screenPreview(width: number, height: number, touch: number) {
  if (![width, height].every(n => Number.isFinite(n) && n > 0)) return null;
  return {
    width, height, ratio: width / height,
    device: touch === 0 ? "monitor" : Math.min(width, height) < 600 ? "phone" : "tablet",
  } as const;
}

/** 动画前记录可见区域，折到一半切换时取各扇的投影并集，避免先闪回整屏。 */
export function visibleFrame(frame: HTMLElement, book: HTMLElement | null) {
  const area = frame.parentElement!.getBoundingClientRect();
  const panels = book && getComputedStyle(book).visibility === "visible" && getComputedStyle(frame).opacity === "0"
    ? Array.from(book.children) : [frame];
  const rects = panels.map(panel => panel.getBoundingClientRect());
  const x = Math.min(...rects.map(rect => rect.left));
  const y = Math.min(...rects.map(rect => rect.top));
  const width = Math.max(...rects.map(rect => rect.right)) - x;
  const height = Math.max(...rects.map(rect => rect.bottom)) - y;
  return {
    left: x - area.left + width / 2 + "px", top: y - area.top + height / 2 + "px",
    width: width + "px", height: height + "px", borderRadius: getComputedStyle(frame).borderRadius,
  };
}

/** 屏幕先收至封面尺寸，停顿后转动铰链。三折机左扇先开，右扇从 40% 处跟进。 */
export function foldTimeline(count: number) {
  const duration = count === 2 ? 2200 : 2600;
  const close = 420;
  const start = close + 280;
  return {
    close, start, duration, total: start + duration,
    left: count === 2 ? duration : duration * 0.58,
    right: start + duration * 0.4,
  };
}

const ease = "cubic-bezier(.32,.72,0,1)";

/** 同一次切换的动画共用生命周期，结束后回到 CSS 布局，取消时不执行旧回调。 */
export function transitionDevice(frame: HTMLElement, previous: ReturnType<typeof visibleFrame> | null,
  book: HTMLElement | null, finish: () => void) {
  const animations: Animation[] = [];
  /** 所有关键帧由浏览器在同一时间线上运行，React 不参与逐帧渲染。 */
  function play(element: Element, frames: Keyframe[], duration: number, delay = 0, easing = "linear") {
    const animation = element.animate(frames, { duration, delay, easing, fill: "backwards" });
    animations.push(animation);
    return animation;
  }

  if (!book) {
    if (previous) play(frame, [previous, visibleFrame(frame, null)], 500, 0, ease);
  } else {
    const count = book.childElementCount;
    const timing = foldTimeline(count);
    const full = visibleFrame(frame, null);
    const closed = { ...full, width: parseFloat(full.width) / count + "px" };
    // 封面和整张预览在转轴打开期间交接，最后由整屏覆盖分片，消除抗锯齿产生的细缝。
    const handoff = timing.close / timing.total;
    const cover = play(frame, [
      { ...(previous ?? full), opacity: 1, easing: ease },
      { ...closed, opacity: 1, offset: handoff },
      { ...full, opacity: 0, offset: handoff },
      { ...full, opacity: 0, offset: 1 - 0.1 * timing.duration / timing.total },
      { ...full, opacity: 1 },
    ], timing.total);
    cover.onfinish = finish;
    play(book, [{ visibility: "hidden" }, { visibility: "hidden" }], timing.close);
    if (count === 2) {
      play(book, [
        { transform: "translate(-75%,-50%)" },
        { transform: "translate(-71%,-50%)", offset: 0.5 },
        { transform: "translate(-50%,-50%)" },
      ], timing.duration * 0.54, timing.start, "ease-in-out");
    }

    const fixed = book.querySelector("[data-fixed]")!;
    const radius = getComputedStyle(frame).borderTopLeftRadius;
    play(fixed, [{ filter: "brightness(.66)" }, { filter: "brightness(1)" }], timing.duration, timing.start);

    /** 两侧绕各自的内沿转动，合拢时保留前后层次，转到侧面时玻璃最暗。 */
    function open(panel: Element, angle: number, delay: number, duration: number) {
      // 固定屏仅在被背板遮住时保留圆角，打开后内侧对齐铰链，不在拼接处露底。
      const edge = angle > 0 ? "Left" : "Right";
      const top = "borderTop" + edge + "Radius";
      const bottom = "borderBottom" + edge + "Radius";
      play(fixed, [
        { [top]: radius, [bottom]: radius },
        { [top]: "0px", [bottom]: "0px" },
      ], duration * .26, delay + duration * .18);
      play(panel, [
        { transform: "translateZ(" + (angle > 0 ? 3 : 1) + "px) rotateY(" + angle + "deg)" },
        { transform: "translateZ(0) rotateY(0)" },
      ], duration, delay, "ease-in-out");
      // 转过 90° 后明确撤下背板，避免 WebKit 平面合成时把外屏镜像叠在内屏上。
      play(panel.querySelector("[data-back]")!, [{ opacity: 1 }, { opacity: 1 }], duration / 2, delay);
      play(panel.querySelector("[data-glare]")!, [{ opacity: 0 }, { opacity: 1 }, { opacity: 0 }], duration, delay);
      if (count === 2) {
        play(panel.querySelector("[data-cover]")!, [{ filter: "blur(0)" }, { filter: "blur(12px)" }], duration / 2, delay);
      }
    }
    open(book.firstElementChild!, 180, timing.start, timing.left);
    if (count === 3) open(book.lastElementChild!, -180, timing.right, timing.total - timing.right);
  }
  return () => {
    for (const animation of animations) {
      animation.onfinish = null;
      animation.cancel();
    }
  };
}
