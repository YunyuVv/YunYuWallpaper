/** 每套颜色依次用于暗部、中间色、亮部与光源。 */
export const palettes = {
  霓蓝: ["#030925", "#2333d7", "#1af6ff", "#ff6b8a"],
  雾青: ["#0b293b", "#237581", "#9bd6cc", "#ffdfa2"],
  暮霞: ["#201c47", "#805597", "#ed8892", "#ffe6af"],
  晴海: ["#062760", "#236cbe", "#6bd8f1", "#f5fcff"],
  松露: ["#102f2c", "#40775a", "#b0cd91", "#fff1b0"],
  极夜: ["#080e2b", "#3b3b97", "#26e7ba", "#dcffbb"],
  星云: ["#100f35", "#5949ad", "#e17ee9", "#ffefd4"],
  陶土: ["#462735", "#b85243", "#f29d63", "#ffebce"],
  银灰: ["#172332", "#53687e", "#adbdc7", "#f8f5ec"],
};

/** 磨砂玻璃独立使用环境色、背光、玻璃染色和透射光，均为最终可见的色值。 */
export const frostPalettes = {
  薄荷绿: ["#397e82", "#d7f3de", "#67c8b0", "#f5ffe8"],
  冰川蓝: ["#254d94", "#c0eaff", "#66b3ed", "#f0faff"],
  极地银: ["#64748a", "#e5e9ef", "#b0bbca", "#fff9ec"],
  鸢尾紫: ["#514687", "#e2d1fd", "#9e9ce7", "#fff2ee"],
  晨曦: ["#a55662", "#ffdfbb", "#ef9d95", "#fff6d9"],
  香槟: ["#866149", "#f5e5cb", "#d5ac82", "#fff7e7"],
  湖青: ["#083c61", "#a9e9e7", "#2bafba", "#edfff4"],
  深海: ["#040f2e", "#4168a5", "#1d438f", "#a9e8ff"],
  月墨: ["#0b101d", "#646d82", "#323d52", "#e0edff"],
  海盐: ["#265477", "#c9f3f4", "#61bcd1", "#fff5dd"],
  暮紫: ["#252046", "#c4bdff", "#8269b5", "#ffdaba"],
  琥珀: ["#783e31", "#ffd9b2", "#db8960", "#fff4ca"],
};

/** 自动模式按种子轮换构图，指定构图后只在该构图内变化。 */
export const layouts = {
  auto: "自动", wave: "叠浪", orbit: "弧环", bloom: "花瓣", eclipse: "月相", plume: "飞羽", arch: "拱门",
} as const;

/** 单独保存磨砂玻璃的布光和位置，旧配方仍使用原来的字段。 */
export type FrostSettings = { layout: keyof typeof layouts; light: number; position: number };

/** 丝绸以暗褶、底染、反光和丝光四个颜色控制从背光面到迎光面的过渡。 */
export const silkPalettes = {
  月光蓝: ["#0b1231", "#263d86", "#768fe1", "#e6edff"],
  香槟金: ["#422b2b", "#aa755d", "#e4ba92", "#fff6de"],
  霜白: ["#424762", "#8f9cb6", "#d8dfeb", "#fffaf4"],
  雾松: ["#0c2a33", "#236460", "#79bfab", "#ecffde"],
  晚樱: ["#512431", "#a85165", "#e7959d", "#ffead7"],
  鸢尾: ["#211638", "#543779", "#ae87d1", "#ffebfa"],
  海湾: ["#021727", "#075076", "#29a9bb", "#cefaff"],
  赤陶: ["#2a1015", "#81262b", "#d76743", "#ffe1ac"],
  曜石: ["#040609", "#1b202a", "#546078", "#c6d1e2"],
  青黛: ["#08182d", "#103c57", "#438795", "#c0ffe7"],
  云霞: ["#332243", "#935579", "#ea9b91", "#ffebc4"],
  冰川: ["#263a66", "#547db4", "#99d4e6", "#fff7ef"],
};

/** 固定垂坠方式后，种子只改变当前布面的弧度、疏密和朝向。 */
export const drapes = {
  auto: "自动", wave: "涟漪", fan: "扇展", twist: "旋折", curtain: "垂幕", wings: "蝶翼", dune: "沙丘",
} as const;

/** 光源方向相对屏幕固定，旋转织物时可以独立观察光泽变化。 */
export type SilkSettings = { drape: keyof typeof drapes; light: number; rotation: number };

/** 预览与导出使用同一画幅，传给上传表单的设备只影响这一次操作。 */
export const frames = {
  "16:9": { name: "桌面", target: "desktop", ratio: 9 / 16 },
  "16:10": { name: "桌面", target: "desktop", ratio: 10 / 16 },
  "9:16": { name: "手机", target: "phone", ratio: 16 / 9 },
  "4:3": { name: "平板", target: "tablet", ratio: 3 / 4 },
  "1:1": { name: "方形", target: "tablet", ratio: 1 },
} as const;

/** 参数标题与初始色板跟随生成器，切换风格时可保留画幅与种子。 */
export const styles = {
  frost: { name: "柔光磨砂玻璃", palette: "薄荷绿", first: "磨砂度", second: "透光率" },
  silk: { name: "丝绸光影", palette: "月光蓝", first: "褶皱起伏", second: "光泽度" },
  glass: { name: "流光曲面", palette: "霓蓝", first: "曲率", second: "高光" },
  landscape: { name: "极简山川", palette: "雾青", first: "山势", second: "雾气" },
  gradient: { name: "渐变艺术", palette: "暮霞", first: "光斑大小", second: "色彩层次" },
  fluid: { name: "流体艺术", palette: "晴海", first: "波幅", second: "丝线密度" },
  galaxy: { name: "星空粒子", palette: "星云", first: "星云宽度", second: "星尘密度" },
  geometry: { name: "几何艺术", palette: "陶土", first: "图形大小", second: "层数" },
  aurora: { name: "极光艺术", palette: "极夜", first: "光幕高度", second: "光束亮度" },
} as const;

/** 可重放的单张作品参数，分辨率独立于构图。 */
export type Recipe = {
  version: 1 | 2; kind: keyof typeof styles; colors: string[]; frame: keyof typeof frames;
  seed: number; first: number; second: number; frost?: FrostSettings; silk?: SilkSettings;
};

/** 返回独立的颜色数组，编辑时不影响预设。 */
export function preset(kind: Recipe["kind"]): Recipe {
  if (kind === "silk") return {
    version: 2, kind, colors: [...silkPalettes[styles.silk.palette]], frame: "16:9",
    seed: 58225, first: 58, second: 62, silk: { drape: "auto", light: 125, rotation: 0 },
  };
  if (kind === "frost") return {
    version: 2, kind, colors: [...frostPalettes[styles.frost.palette]], frame: "16:9",
    seed: 58225, first: 56, second: 64, frost: { layout: "auto", light: 135, position: 42 },
  };
  return { version: 1, kind, colors: [...palettes[styles[kind].palette]], frame: "16:9",
    seed: kind === "glass" ? 58225 : 58216, first: 56, second: 60 };
}

/** 顺序是配方协议的一部分。旧版自动构图仍每三张循环，固定构图不随种子跳转。 */
export function compositionIndex(recipe: Recipe) {
  const silk = recipe.kind === "silk";
  const key = silk ? recipe.silk?.drape : recipe.frost?.layout;
  const count = recipe.version === 1 ? 3 : 6;
  if (key === "auto") return (recipe.seed - 1) % count;
  const index = Object.keys(silk ? drapes : layouts).indexOf(key ?? "") - 1;
  if (index < 0 || index >= count) throw new Error("无法识别构图");
  return index;
}

/** 批量种子按序循环，单张参数也可直接作为新一批的起点。 */
export function variation(base: Recipe, offset: number): Recipe {
  return { ...base, seed: (base.seed - 1 + offset) % 999999 + 1 };
}

/** 横屏与竖屏都按长边指定档位。 */
export function dimensions(frame: Recipe["frame"], edge: number) {
  const { ratio } = frames[frame];
  return { width: Math.round(edge / Math.max(1, ratio)), height: Math.round(edge * Math.min(1, ratio)) };
}

/** 只接收本版工坊可重放的有限参数，不把文件内容当作绘图指令。 */
export function readRecipe(text: string): Recipe {
  const data = JSON.parse(text);
  const materialV2 = data?.version === 2 && (data.kind === "silk" || data.kind === "frost");
  if ((!materialV2 && data?.version !== 1) || typeof data.kind !== "string" || !Object.hasOwn(styles, data.kind) ||
      typeof data.frame !== "string" || !Object.hasOwn(frames, data.frame) ||
      !Number.isInteger(data.seed) || data.seed < 1 || data.seed > 999999 ||
      ![data.first, data.second].every(value => Number.isInteger(value) && value >= 0 && value <= 100) ||
      !Array.isArray(data.colors) || data.colors.length !== 4 ||
      !data.colors.every((value: unknown) => typeof value === "string" && /^#[\da-f]{6}$/i.test(value))) {
    throw new Error("无法识别工坊参数");
  }
  const { kind, frame, seed, first, second, colors } = data;
  const recipe: Recipe = { version: data.version, kind, frame, seed, first, second, colors };
  if (kind === "silk") {
    const { drape, light, rotation } = data.silk ?? {};
    if (typeof drape !== "string" || !Object.hasOwn(drapes, drape) ||
        ![light, rotation].every(value => Number.isInteger(value) && value >= 0 && value < 360)) {
      throw new Error("无法识别丝绸光影参数");
    }
    recipe.silk = { drape: drape as SilkSettings["drape"], light, rotation };
  }
  if (kind === "frost") {
    const { layout, light, position } = data.frost ?? {};
    if (typeof layout !== "string" || !Object.hasOwn(layouts, layout) ||
        !Number.isInteger(light) || light < 0 || light > 359 ||
        !Number.isInteger(position) || position < 0 || position > 100) {
      throw new Error("无法识别磨砂玻璃参数");
    }
    recipe.frost = { layout: layout as FrostSettings["layout"], light, position };
  }
  if (kind === "silk" || kind === "frost") compositionIndex(recipe);
  return recipe;
}
