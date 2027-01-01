import { compositionIndex, type Recipe } from "./model.ts";
import { fragmentSource, vertexSource } from "./frost-shader.ts";

const tileSize = 1024;

/** 种子决定构图族和轮廓扰动，同一张图的所有瓦片共享一组参数。 */
export function frostScene(recipe: Recipe, random: () => number) {
  if (!recipe.frost) throw new Error("缺少磨砂玻璃参数");
  const { light, position } = recipe.frost;
  const angle = light * Math.PI / 180;
  return {
    composition: compositionIndex(recipe),
    sun: [Math.cos(angle), Math.sin(angle)], position: position / 100,
    form: Array.from({ length: 4 }, () => random() * 2 - 1),
    motion: Array.from({ length: 4 }, () => random() * 2 - 1),
    colors: recipe.colors.map(hex => [1, 3, 5].map(start => parseInt(hex.slice(start, start + 2), 16) / 255)),
    frost: recipe.first / 100, transmission: recipe.second / 100,
  };
}

/** 唯一的离屏 WebGL 画布由缩略图、预览和导出共用，避免一张底片占一个上下文。 */
function createRenderer() {
  const canvas = document.createElement("canvas");
  canvas.width = canvas.height = tileSize;
  const gl = canvas.getContext("webgl2", { alpha: false, antialias: false, depth: false, stencil: false });
  if (!gl) throw new Error("柔光磨砂玻璃需要浏览器支持 WebGL 2");
  const program = gl.createProgram();
  if (!program) throw new Error("无法初始化磨砂玻璃渲染器");
  for (const [type, source] of [[gl.VERTEX_SHADER, vertexSource], [gl.FRAGMENT_SHADER, fragmentSource]] as const) {
    const shader = gl.createShader(type);
    if (!shader) throw new Error("无法创建着色器");
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) {
      const reason = gl.getShaderInfoLog(shader);
      gl.deleteShader(shader);
      gl.deleteProgram(program);
      throw new Error("磨砂玻璃着色器编译失败 " + reason);
    }
    gl.attachShader(program, shader);
    gl.deleteShader(shader);
  }
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) {
    const reason = gl.getProgramInfoLog(program);
    gl.deleteProgram(program);
    throw new Error("磨砂玻璃着色器编译失败 " + reason);
  }
  gl.useProgram(program);
  gl.disable(gl.DITHER);
  const uniforms = ["size", "origin", "sun", "form", "motion", "deep", "sky", "tint", "light",
    "frost", "transmission", "position", "composition", "refined"];
  const loc = Object.fromEntries(uniforms.map(name => [name, gl.getUniformLocation(program, name)]));
  return { gl, canvas, loc };
}

let renderer: ReturnType<typeof createRenderer> | undefined;

/** 全图坐标驱动分块渲染。每次让出线程后都恢复本图参数，允许预览和导出交替绘制。 */
export async function renderFrost(ctx: CanvasRenderingContext2D, recipe: Recipe, random: () => number, signal?: AbortSignal) {
  signal?.throwIfAborted();
  const scene = frostScene(recipe, random);
  const { width, height } = ctx.canvas;
  if (!renderer || renderer.gl.isContextLost()) renderer = createRenderer();
  const { gl, canvas, loc } = renderer;
  for (let y = 0; y < height; y += tileSize) {
    if (y > 0) await new Promise(resolve => setTimeout(resolve, 0));
    signal?.throwIfAborted();
    if (gl.isContextLost()) throw new Error("图形上下文已丢失，请重新生成");
    gl.uniform2f(loc.size, width, height);
    gl.uniform2fv(loc.sun, scene.sun);
    gl.uniform4fv(loc.form, scene.form);
    gl.uniform4fv(loc.motion, scene.motion);
    gl.uniform1f(loc.frost, scene.frost);
    gl.uniform1f(loc.transmission, scene.transmission);
    gl.uniform1f(loc.position, scene.position);
    gl.uniform1i(loc.composition, scene.composition);
    gl.uniform1i(loc.refined, recipe.version === 2 ? 1 : 0);
    ["deep", "sky", "tint", "light"].forEach((name, i) => gl.uniform3fv(loc[name], scene.colors[i]));
    const h = Math.min(tileSize, height - y);
    for (let x = 0; x < width; x += tileSize) {
      const w = Math.min(tileSize, width - x);
      gl.viewport(0, 0, w, h);
      gl.uniform2f(loc.origin, x, y + h);
      gl.drawArrays(gl.TRIANGLES, 0, 3);
      ctx.drawImage(canvas, 0, tileSize - h, w, h, x, y, w, h);
    }
    if (gl.isContextLost() || ctx.isContextLost?.()) throw new Error("画布内存不足，请降低分辨率");
  }
}
