import assert from "node:assert/strict";
import { test } from "node:test";
import { paint } from "../src/app/admin/studio/engine.ts";
import { glassPainter } from "../src/app/admin/studio/glass.ts";
import { frostScene } from "../src/app/admin/studio/frost.ts";
import { silkScene } from "../src/app/admin/studio/silk.ts";
import { compositionIndex, dimensions, drapes, frames, frostPalettes, layouts, preset, readRecipe, silkPalettes,
  styles, variation } from "../src/app/admin/studio/model.ts";
import { measure, review } from "../src/app/admin/studio/curation.ts";

test("画幅按长边导出，桌面、手机与平板的比例和目标设备一致", () => {
  assert.deepEqual(dimensions("16:9", 3840), { width: 3840, height: 2160 });
  assert.deepEqual(dimensions("16:10", 7680), { width: 7680, height: 4800 });
  assert.deepEqual(dimensions("9:16", 5120), { width: 2880, height: 5120 });
  assert.deepEqual(dimensions("4:3", 3840), { width: 3840, height: 2880 });
  assert.deepEqual(dimensions("1:1", 3840), { width: 3840, height: 3840 });
  assert.equal(frames["9:16"].target, "phone");
  assert.equal(frames["4:3"].target, "tablet");
});

test("起始种子到达上限后回绕，50 张不重复，单幅参数独立重放", () => {
  const base = { ...preset("gradient"), seed: 999998 };
  const batch = Array.from({ length: 50 }, (_, i) => variation(base, i));
  assert.equal(batch[2].seed, 1);
  assert.equal(new Set(batch.map(item => item.seed)).size, 50);
  assert.deepEqual(readRecipe(JSON.stringify(batch[25])), batch[25]);
  assert.equal(base.seed, 999998);
});

test("非法参数不进入绘图，导入只保留支持的属性", () => {
  const base = preset("landscape");
  for (const input of [{ version: 2 }, { kind: "__proto__" }, { frame: "constructor" }, { seed: 0 },
    { seed: 1000000 }, { seed: 2.5 }, { second: -1 }, { first: "42" }, { first: 101 }, { colors: [] },
    { colors: ["#112233", "#112233", "#112233", "invalid"] }]) {
    assert.throws(() => readRecipe(JSON.stringify({ ...base, ...input })));
  }
  assert.deepEqual(readRecipe(JSON.stringify({ ...base, extra: true })), base);
});

/** 记录逻辑坐标与色标，忽略画布缩放，检查高清重绘不会重排构图。 */
async function trace(recipe, edge) {
  const commands = [];
  const canvas = { getContext: () => context };
  const context = {
    canvas, isContextLost: () => false,
    /** 不比较预览和高清文件各自的缩放倍数。 */
    scale() {},
  };
  for (const name of ["fillRect", "arc", "moveTo", "lineTo", "quadraticCurveTo", "bezierCurveTo",
    "save", "restore", "rotate", "translate", "beginPath", "closePath", "fill", "stroke", "clip",
    "createLinearGradient", "createRadialGradient", "addColorStop"]) {
    context[name] = (...args) => {
      for (const value of args) if (typeof value === "number") assert.ok(Number.isFinite(value));
      commands.push([name, ...args]);
      return context;
    };
  }
  await paint(canvas, recipe, edge);
  return JSON.stringify(commands);
}

for (const kind of Object.keys(styles).filter(name => !["glass", "frost", "silk"].includes(name))) {
  test(styles[kind].name + "的同种子预览与高清构图一致，换种子改变画面", async () => {
    const recipe = preset(kind);
    const preview = await trace(recipe, 384);
    assert.equal(preview, await trace(recipe, 7680));
    assert.notEqual(preview, await trace(variation(recipe, 1), 384));
  });
}

test("丝绸光影校验构图、光源和旋转，导入旧配方不保留丝绸字段", () => {
  const recipe = preset("silk");
  const silk = { drape: "fan", light: 0, rotation: 359 };
  const custom = { ...recipe, silk };
  assert.deepEqual(readRecipe(JSON.stringify(custom)), custom);
  for (const invalid of [null, {}, { ...silk, drape: "constructor" }, { ...silk, light: 360 },
    { ...silk, rotation: -1 }, { ...silk, light: "0" }, { ...silk, rotation: 45.5 }]) {
    assert.throws(() => readRecipe(JSON.stringify({ ...recipe, silk: invalid })));
  }
  const frost = preset("frost");
  assert.deepEqual(readRecipe(JSON.stringify({ ...frost, silk })), frost);
});

/** 使用固定的输入检查 Three.js 几何与着色器参数，避免依赖浏览器或显卡。 */
function inspectSilk(recipe, thumbnail = false) {
  const { scene, fabric } = silkScene(recipe, () => .38, thumbnail);
  try {
    assert.equal(scene.children[0], fabric);
    assert.ok(fabric.isMesh);
    const { position, normal, along, ambient } = fabric.geometry.attributes;
    assert.ok([position, normal, along, ambient].every(attr => attr.array.every(Number.isFinite)));
    assert.ok(ambient.array.every(n => n >= 0 && n <= 1));
    fabric.geometry.computeBoundingBox();
    const { min, max } = fabric.geometry.boundingBox;
    assert.ok(min.z < 0 && max.z > 0);
    const { lamp, gloss } = fabric.material.uniforms;
    return { positions: position.array, lamp: lamp.value.toArray(), gloss: gloss.value, angle: fabric.rotation.z };
  } finally {
    fabric.geometry.dispose();
    fabric.material.dispose();
  }
}

test("丝绸网格可重放，调灯和旋转不会改变网格顶点", () => {
  const base = preset("silk");
  const wave = inspectSilk(base);
  assert.deepEqual(inspectSilk(readRecipe(JSON.stringify(base))), wave);
  const fan = inspectSilk(variation(base, 1)), twist = inspectSilk(variation(base, 2));
  assert.notDeepEqual(fan.positions, wave.positions);
  assert.notDeepEqual(twist.positions, fan.positions);
  const locked = { ...base, silk: { ...base.silk, drape: "fan", light: 90, rotation: 60 }, second: 0 };
  const edited = inspectSilk(locked);
  assert.deepEqual(edited.positions, fan.positions);
  assert.notDeepEqual(edited.lamp, fan.lamp);
  assert.equal(edited.gloss, 0);
  assert.ok(Math.abs(edited.angle - fan.angle - Math.PI / 3) < 1e-6);
  assert.notDeepEqual(inspectSilk({ ...locked, first: 0 }).positions, edited.positions);
  assert.ok(inspectSilk(locked, true).positions.length < edited.positions.length);
});

test("中止的丝绸输出在加载渲染器前返回", async () => {
  const canvas = { getContext: () => ({ canvas }) };
  await assert.rejects(paint(canvas, preset("silk"), 7680, AbortSignal.abort()), { name: "AbortError" });
});

test("磨砂玻璃专用参数重放，非法构图、位置和角度拒绝导入，旧流光配方不带新字段", () => {
  const base = preset("frost");
  const custom = { ...base, colors: frostPalettes.极地银, frost: { layout: "orbit", light: 359, position: 0 } };
  assert.deepEqual(readRecipe(JSON.stringify(custom)), custom);
  for (const frost of [null, {}, { ...base.frost, layout: "__proto__" }, { ...base.frost, light: 360 },
    { ...base.frost, position: 101 }, { ...base.frost, position: -1 }, { ...base.frost, light: "60" }]) {
    assert.throws(() => readRecipe(JSON.stringify({ ...base, frost })));
  }
  const old = preset("glass");
  assert.deepEqual(readRecipe(JSON.stringify({ ...old, frost: base.frost })), old);
  assert.equal(old.seed, 58225);
  assert.equal(old.second, 60);
});

test("磨砂玻璃固定构图、材质、布光和位置进入渲染参数", () => {
  const base = preset("frost");
  const scene = recipe => frostScene(recipe, () => .75);
  const recipes = [0, 1, 2, 3, 4, 5].map(i => variation(base, i));
  assert.deepEqual(recipes.map(r => scene(r).composition), [0, 1, 2, 3, 4, 5]);
  for (const recipe of recipes) {
    const settings = { ...recipe, first: 0, second: 100, frost: { layout: "bloom", position: 25, light: 90 } };
    const s = scene(readRecipe(JSON.stringify(settings)));
    assert.equal(s.composition, 2);
    assert.equal(s.frost, 0);
    assert.equal(s.transmission, 1);
    assert.equal(s.position, .25);
    assert.ok(Math.abs(s.sun[0]) < 1e-6 && s.sun[1] === 1);
    assert.ok(s.colors.flat().every(c => c >= 0 && c <= 1));
  }
});

for (const [kind, field, options, swatches] of [
  ["frost", "layout", layouts, frostPalettes], ["silk", "drape", drapes, silkPalettes],
]) {
  test(styles[kind].name + "的旧参数按三张轮换，新参数支持六种构图和十二套配色", () => {
    const base = preset(kind);
    const parse = obj => readRecipe(JSON.stringify(obj));
    assert.equal(base.version, 2);
    const original = { ...base, version: 1 };
    assert.deepEqual(parse(original), original);
    const auto = recipe => Array.from({ length: 7 }, (_, i) => compositionIndex(variation(recipe, i)));
    assert.deepEqual(auto(original), [0, 1, 2, 0, 1, 2, 0]);
    assert.deepEqual(auto(base), [0, 1, 2, 3, 4, 5, 0]);
    assert.throws(() => parse({ ...base, version: 3 }));
    assert.equal(Object.keys(swatches).length, 12);
    for (const colors of Object.values(swatches)) assert.deepEqual(parse({ ...base, colors }).colors, colors);
    for (const [index, key] of Object.keys(options).slice(1).entries()) {
      const fixed = { ...base, [kind]: { ...base[kind], [field]: key } };
      assert.equal(compositionIndex(variation(parse(fixed), 8)), index);
      const legacy = { ...fixed, version: 1 };
      if (index < 3) assert.deepEqual(parse(legacy), legacy);
      else assert.throws(() => parse(legacy));
    }
  });
}

test("六种绸面使用不同的三维网格，固定与自动构图可重放同一种子", () => {
  const base = preset("silk");
  const meshes = [];
  for (const [index, drape] of Object.keys(drapes).slice(1).entries()) {
    const recipe = variation(base, index);
    const { positions } = inspectSilk(recipe, true);
    assert.deepEqual(inspectSilk({ ...recipe, silk: { ...recipe.silk, drape } }, true).positions, positions);
    for (const other of meshes) assert.notDeepEqual(positions, other);
    meshes.push(positions);
  }
});

/** 用规则灰阶图独立验证质量阈值，避免依赖显卡的颜色舍入。 */
function graySample(value) {
  const data = new Uint8ClampedArray(96 * 64 * 4);
  for (let i = 0; i < data.length; i += 4) {
    const shade = value(i / 4 % 96, Math.floor(i / 384));
    data.set([shade, shade, shade, 255], i);
  }
  return measure(data, 96);
}

test("精选排除过曝、过暗、过密与失败样张，保留有层次的深浅渐变", () => {
  const dark = graySample(x => x < 50 ? 0 : 98);
  const bright = graySample(x => x < 50 ? 255 : 160);
  const dense = graySample((x, y) => (x + y) % 2 ? 190 : 40);
  const dusk = graySample(x => 12 + x * .65);
  const snow = graySample(x => 177 + x * .72);
  assert.deepEqual(review([dark, bright, dense, null, dusk, snow], [0, 1, 2, 3, 4, 5]),
    ["过暗", "过曝", "过密", "预览失败", "", ""]);
  assert.deepEqual(review([null, dark], [0, 1]), ["预览失败", "过暗"]);
});

test("同构图去重保留更清晰的一张，另一构图的相似明暗不互相淘汰", () => {
  const a = graySample(x => 65 + x);
  const b = graySample(x => 62 + x * 1.1);
  const c = graySample((_, y) => 75 + y);
  assert.deepEqual(review([a, b, a, c], [1, 1, 2, 1]), ["近似 02", "", "", "候补"]);
  assert.deepEqual(review([a, a], [0, 0]), ["", "近似 01"]);
});

test("取消磨砂玻璃高清导出时不分配 WebGL 资源", async () => {
  const canvas = { getContext: () => ({ canvas }) };
  await assert.rejects(paint(canvas, preset("frost"), 7680, AbortSignal.abort()), { name: "AbortError" });
});

test("流光曲面分块绘制的像素与整幅一致，最后一段没有接缝", () => {
  const rows = glassPainter(preset("glass"), () => 0.27, 64, 36);
  const full = new Uint8ClampedArray(64 * 36 * 4), parts = full.slice();
  rows(full, 0);
  rows(parts.subarray(0, 64 * 27 * 4), 0);
  rows(parts.subarray(64 * 27 * 4), 27);
  assert.deepEqual(full, parts);
  assert.ok(full.every((v, i) => i % 4 !== 3 || v === 255));
});

test("流光曲面可重复渲染，换种子和调整光线生效，取消导出不提交像素", async () => {
  const recipe = preset("glass");
  let result;
  const canvas = { getContext: () => ({
    canvas, createImageData: (w, h) => ({ data: new Uint8ClampedArray(w * h * 4) }),
    putImageData: image => { result = image.data; },
  }) };
  await paint(canvas, recipe, 128);
  const first = result;
  await paint(canvas, readRecipe(JSON.stringify(recipe)), 128);
  assert.deepEqual(first, result);
  await paint(canvas, variation(recipe, 1), 128);
  assert.notDeepEqual(first, result);
  await paint(canvas, { ...recipe, second: 0 }, 128);
  assert.notDeepEqual(first, result);
  result = undefined;
  await assert.rejects(paint(canvas, recipe, 128, AbortSignal.abort()), { name: "AbortError" });
  assert.equal(result, undefined);
});
