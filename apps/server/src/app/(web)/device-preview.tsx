import { useEffect, useLayoutEffect, useRef, useState, type CSSProperties, type ReactNode } from "react";
import { Laptop, RotateCcw, Tablet } from "lucide-react";
import { screenPreview, transitionDevice, visibleFrame } from "./device-motion";
import s from "./device-preview.module.css";

const devices = { laptop: "笔记本", tablet: "平板", duo: "双折叠 Duo", tri: "三折叠" } as const;
const layouts = { both: "并排", landscape: "横放", portrait: "竖放" } as const;

/** 跟随本机时保留手动选择，关闭开关可回到上一次的设备和方向。 */
type Choice = { device: keyof typeof devices; layout: keyof typeof layouts; follow: boolean };

/** 控件图标按真实折叠轴数量区分双折和三折。 */
function DeviceIcon({ device }: Pick<Choice, "device">) {
  if (device === "laptop") return <Laptop size={18} />;
  if (device === "tablet") return <Tablet size={17} style={{ transform: "rotate(90deg)" }} />;
  return <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7" aria-hidden>
    <rect x="2" y="4" width="20" height="16" rx="3" />
    <path strokeDasharray="2 2" d={device === "duo" ? "M12 5v14" : "M9 5v14 M15 5v14"} />
  </svg>;
}

/** 选中底色随按钮尺寸与位置滑动，窄屏缩短文案后重新测量。 */
function DeviceBar({ choice, select }: { choice: Choice; select: (next: Choice) => void }) {
  const bar = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    const toolbar = bar.current!;
    const active = toolbar.querySelector<HTMLElement>('[aria-pressed="true"], [aria-checked="true"]')!;
    /** 使用布局坐标，不受按钮悬停或父元素变换影响。 */
    function align() {
      toolbar.style.setProperty("--offset", active.offsetLeft + "px");
      toolbar.style.setProperty("--size", active.offsetWidth + "px");
    }
    align();
    const observer = new ResizeObserver(align);
    observer.observe(toolbar);
    return () => observer.disconnect();
  }, [choice]);
  return <div className={s.bar} ref={bar} role="group" aria-label="预览设备">
    <button role="switch" aria-checked={choice.follow} aria-label="本机屏幕" title="按本机屏幕比例预览"
      onClick={() => select({ ...choice, follow: !choice.follow })}>
      <span className={s.toggle} />本机<span className={s.long}>屏幕</span>
    </button>
    <span className={s.divider} />
    {(Object.keys(devices) as Array<Choice["device"]>).map(device => <button key={device}
      aria-label={devices[device]} aria-pressed={!choice.follow && choice.device === device}
      onClick={() => select({ ...choice, follow: false, device })}>
      <DeviceIcon device={device} />
      <span>{device === "duo" ? <>双折叠<span className={s.long}> Duo</span></> : devices[device]}</span>
    </button>)}
  </div>;
}

/** 正面在同一张等比裁切的整图上开窗，背面分别为外屏和金属背壳。 */
function FoldPanels({ count, src, book }: {
  count: number; src: string; book: React.RefObject<HTMLDivElement | null>;
}) {
  return <div className={s.book} ref={book} aria-hidden>
    {Array.from({ length: count }, (_, i) => <div key={i} className={s.panel}>
      <div className={s.front} data-fixed={i === 1 ? "" : undefined}>
        <div className={s.skin} style={{ left: -100 * i + "%" }}>
          <div className={s.glass}><img src={src} alt="" /></div>
        </div>
        <span data-glare="" />
      </div>
      {i === 0 && <div data-back="" className={s.cover}>
        <div className={s.glass}><img data-cover="" src={src} alt="" /></div>
      </div>}
      {i === 2 && <div data-back="" className={s.metal}><img src="/yunyu-128.png" alt="" /></div>}
    </div>)}
  </div>;
}

/** 本机预览只读当前屏幕比例，窗口变化和设备旋转时重新取值。 */
function readScreen() {
  return screenPreview(window.screen.width, window.screen.height, navigator.maxTouchPoints);
}

/** 详情页独立管理设备和动画，纯净预览期间保留选项，不改变成品或壁纸地址。 */
export function DevicePreview({ src, children, ready, hidden }: {
  src: string; children: ReactNode; ready: boolean; hidden: boolean;
}) {
  const [choice, setChoice] = useState<Choice>({ device: "laptop", layout: "both", follow: false });
  const [screen, setScreen] = useState<ReturnType<typeof readScreen>>(null);
  const [reduced, setReduced] = useState(false);
  const [playing, setPlaying] = useState(false);
  const frame = useRef<HTMLDivElement>(null);
  const book = useRef<HTMLDivElement>(null);
  const previous = useRef<ReturnType<typeof visibleFrame> | null>(null);
  const device = choice.follow ? screen?.device ?? "laptop" : choice.device;
  const paired = !choice.follow && device === "tablet" && choice.layout === "both";
  const count = device === "duo" ? 2 : device === "tri" ? 3 : 1;

  useEffect(() => {
    const motion = window.matchMedia("(prefers-reduced-motion: reduce)");
    /** 用户开启减少动态效果时立即恢复完整静态预览。 */
    function updateMotion() {
      setReduced(motion.matches);
      if (motion.matches) setPlaying(false);
    }
    /** 旧投影坐标在窗口变化后失效，由 CSS 按新尺寸重排。 */
    function resize() {
      setPlaying(false);
      if (choice.follow) setScreen(readScreen());
    }
    updateMotion();
    motion.addEventListener("change", updateMotion);
    window.addEventListener("resize", resize);
    window.screen.orientation?.addEventListener("change", resize);
    return () => {
      motion.removeEventListener("change", updateMotion);
      window.removeEventListener("resize", resize);
      window.screen.orientation?.removeEventListener("change", resize);
    };
  }, [choice.follow]);

  /** 在 React 改变布局前取当前可见位置，快速连点也从屏幕上的实际位置继续。 */
  function select(next: Choice) {
    previous.current = visibleFrame(frame.current!, book.current);
    if (next.follow) setScreen(readScreen());
    setPlaying(!reduced && !next.follow && (next.device === "duo" || next.device === "tri"));
    setChoice(next);
  }

  useLayoutEffect(() => {
    const from = previous.current;
    previous.current = null;
    if (hidden || reduced || !frame.current?.animate) {
      setPlaying(false);
      return;
    }
    if (from || book.current) return transitionDevice(frame.current, from, book.current, () => setPlaying(false));
  }, [choice, hidden, reduced, playing, ready, src]);

  return <div className={s.preview} hidden={hidden}>
    <div className={s.area}>
      <div className={s.scene} data-device={device} data-layout={choice.follow ? "screen" : choice.layout}
        style={{ "--ratio": choice.follow && screen ? screen.ratio : undefined, "--panels": count } as CSSProperties}>
        {playing && ready && count > 1 && <FoldPanels count={count} src={src} book={book} />}
        <div className={s.frame} ref={frame}>
          <div className={s.glass}>{children}</div>
          <span className={s.camera} />
          <span className={s.base} />
          <span className={s.stand} />
        </div>
        <div className={s.companion} data-visible={paired} aria-hidden>
          <div className={s.glass}>{paired && <img src={src} alt="" />}</div>
          <span className={s.camera} />
        </div>
      </div>
    </div>
    <DeviceBar choice={choice} select={select} />
    <div className={s.extras}>
      {choice.follow && screen && <span role="status">{screen.width} × {screen.height}</span>}
      {!choice.follow && device === "tablet" && (Object.keys(layouts) as Array<Choice["layout"]>).map(layout =>
        <button key={layout} aria-pressed={choice.layout === layout}
          onClick={() => select({ ...choice, layout })}>{layouts[layout]}</button>)}
      {count > 1 && !reduced && <button aria-label="重播折叠动画" onClick={() => select({ ...choice })}>
        <RotateCcw size={14} />重播
      </button>}
    </div>
  </div>;
}
