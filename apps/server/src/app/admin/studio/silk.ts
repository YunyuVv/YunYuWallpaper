import {
  BufferAttribute, Color, DoubleSide, Mesh, OrthographicCamera, PlaneGeometry, Scene, ShaderMaterial,
  Vector2, Vector3, WebGLRenderer,
} from "three";
import { compositionIndex, drapes, type Recipe } from "./model.ts";
import { silkFragment, silkVertex } from "./silk-shader.ts";

const tileSize = 1024;

/** 沿每条纬线查看前后几处相邻褶峰的仰角，估算缝隙中能接收的环境光。 */
function shadeFolds(geometry: PlaneGeometry) {
  const { widthSegments: columns, heightSegments: rows } = geometry.parameters;
  const stride = columns + 1;
  const points = geometry.getAttribute("position");
  const ambient = new Float32Array(points.count);
  const along = new Float32Array(points.count * 3);
  const steps = [3, 7, 13, 22, 36].map(step => Math.round(step * rows / 320));
  for (let i = 0; i < points.count; i++) {
    // 相邻经线点的差分即丝束走向，边界用单侧差分。
    const left = i % stride === 0 ? i : i - 1;
    const right = i % stride === columns ? i : i + 1;
    along[3 * i] = points.getX(right) - points.getX(left);
    along[3 * i + 1] = points.getY(right) - points.getY(left);
    along[3 * i + 2] = points.getZ(right) - points.getZ(left);
    const y = points.getY(i), z = points.getZ(i);
    let horizon = 0;
    for (let direction = -1; direction <= 1; direction += 2) {
      let peak = 0;
      for (const step of steps) {
        const j = i + direction * step * stride;
        if (j < 0 || j >= points.count) break;
        const dy = points.getY(j) - y, dz = points.getZ(j) - z;
        peak = Math.max(peak, dz / Math.sqrt(dy * dy + dz * dz + .003));
      }
      horizon += peak;
    }
    ambient[i] = 1 - .5 * horizon;
  }
  geometry.setAttribute("ambient", new BufferAttribute(ambient, 1));
  geometry.setAttribute("along", new BufferAttribute(along, 3));
}

/** 在布面局部坐标中沿经向弯曲、纬向收束。网格外沿超出取景框，旋转与竖屏时也能覆盖四角。 */
export function silkScene(recipe: Recipe, random: () => number, thumbnail = false) {
  if (!recipe.silk) throw new Error("缺少丝绸光影参数");
  const { rotation, light } = recipe.silk;
  const shape = Object.keys(drapes)[compositionIndex(recipe) + 1];
  const refined = recipe.version === 2;
  const phase = random() * Math.PI * 2, offset = random() * 2 - 1;
  const tilt = (random() - .5) * 1.45 + (random() < .5 ? -.32 : .32);
  const curvature = .2 + random() * .24, spacing = (8.3 + random() * 4.8) * (refined ? .78 : 1);
  const focus = random() * 1.2 - .6;
  const amplitude = .042 + .205 * recipe.first / 100;
  const angle = light * Math.PI / 180;
  // 底片降低采样密度，主预览、大图和下载共用完整网格与相同的连续曲面方程。
  const columns = thumbnail ? 48 : 128, rows = thumbnail ? 120 : 320;
  const geometry = new PlaneGeometry(3.2, 5.6, columns, rows);
  const vertices = geometry.getAttribute("position");

  // 每列共享一条垂坠中心线。弯折改变纵深和投影间距，靠近镜头的褶边可遮住后层。
  for (let col = 0; col <= columns; col++) {
    const u = vertices.getX(col);
    if (shape === "curtain" || shape === "wings" || shape === "dune") {
      // 垂幕的褶裥向下散开，蝶翼从一个收束点向两边舒展，沙丘只在下半幅隆起。
      const span = Math.sqrt((u - focus * .62) ** 2 + .021);
      const width = shape === "wings" ? .052 + 1.18 * span : 1.04 + .21 * u;
      const center = shape === "dune" ? -.22 + .21 * Math.cos(2.7 * u + phase) + .12 * offset
        : shape === "wings" ? .14 * Math.sin(3.1 * u + phase) : .09 * Math.cos(2.3 * u + phase);
      for (let row = 0; row <= rows; row++) {
        const index = row * (columns + 1) + col;
        const v = vertices.getY(index);
        let y = center + width * v + .07 * v ** 3;
        let z: number;
        if (shape === "dune") {
          // 不对称脊线和远处的第二条低脊共用一块连续曲面。
          const ridge = v / (.22 + .06 * Math.sin(3.4 * u + phase));
          const far = (v + .43 + .15 * Math.sin(2.1 * u + offset)) / .24;
          z = amplitude * (1.6 * Math.exp(-ridge * ridge) + .92 * Math.exp(-far * far));
          y += z * (.24 + .21 * u);
          z += .14 * Math.sin(1.62 * u + phase + v) - .16 * v;
        } else if (shape === "wings") {
          const a = v * spacing + phase + .68 * Math.sin(3.7 * v + u);
          const pleat = amplitude * (.29 + .72 * Math.min(1, span));
          y += pleat * .41 * Math.sin(a);
          z = pleat * Math.cos(a) + .14 * Math.sin(3.5 * span + offset);
        } else {
          const a = v * (spacing + 1.8) + phase + .48 * Math.sin(u * 2.4 + v * 3.3);
          const fall = amplitude * (.64 + .3 * Math.sin(3.9 * v + offset));
          y += fall * .44 * Math.sin(a);
          z = fall * (Math.cos(a) + .17 * Math.sin(a * 2.)) + .14 * Math.sin(2.4 * v + u + phase);
        }
        vertices.setXYZ(index, u, y, z);
      }
      continue;
    }
    const bend = shape === "wave" ? curvature * Math.sin(2.35 * u + offset)
      : shape === "fan" ? .22 * Math.cos(2.6 * u + phase) : .36 * Math.tanh(3.1 * (u - focus));
    const spread = shape === "fan" ? 1.08 + .54 * Math.tanh(2.5 * (u - focus))
      : 1. + .18 * Math.sin(2.5 * u + phase);
    const curl = shape === "twist" ? Math.tanh(3.8 * (u - focus)) : Math.sin(2.3 * u + phase);
    for (let row = 0; row <= rows; row++) {
      const index = row * (columns + 1) + col;
      const v = vertices.getY(index);
      const drift = Math.sin(3.15 * v + 1.4 * u + phase);
      const a = v * spacing + phase + (refined ? .81 : 1.22) * drift + .66 * Math.sin(1.8 * u - v * 4.);
      const strength = amplitude * (.66 + .34 * Math.cos(2.5 * u - v * 3.8 + offset));
      const y = bend + v * spread + .052 * v ** 3 + .085 * Math.sin(4.1 * u + v * 2.3 + phase)
        + strength * (.34 * Math.sin(a) + .55 * curl * Math.cos(a));
      const z = strength * (Math.cos(a) + .22 * Math.sin(2 * a + offset) + .48 * drift)
        + .18 * Math.sin(2.2 * u + 2.8 * v + phase);
      vertices.setXYZ(index, u, y, z);
    }
  }
  geometry.computeVertexNormals();
  shadeFolds(geometry);
  const material = new ShaderMaterial({
    side: DoubleSide, vertexShader: silkVertex, fragmentShader: silkFragment,
    uniforms: {
      dye: { value: recipe.colors.map(hex => new Color(hex).convertLinearToSRGB()) },
      lamp: { value: new Vector3(Math.cos(angle), Math.sin(angle), .74).normalize() },
      gloss: { value: recipe.second / 100 }, pixelOrigin: { value: new Vector2() },
      refined: { value: refined },
    },
  });
  const fabric = new Mesh(geometry, material);
  const slant = shape === "curtain" ? Math.PI / 2 + tilt * .32 : shape === "dune" ? tilt * .21 : tilt;
  fabric.rotation.z = slant + rotation * Math.PI / 180 + (recipe.frame === "9:16" ? Math.PI / 2 : 0);
  const scene = new Scene();
  scene.add(fabric);
  return { scene, fabric };
}

/** 所有画面共用一个有深度缓冲的渲染器，避免每张候选各自创建 WebGL 上下文。 */
function createRenderer() {
  const canvas = document.createElement("canvas");
  const context = canvas.getContext("webgl2", { antialias: true, depth: true, alpha: false });
  if (!context) throw new Error("丝绸光影需要浏览器支持 WebGL 2");
  const renderer = new WebGLRenderer({ canvas, context });
  renderer.setScissorTest(true);
  return renderer;
}

let shared: WebGLRenderer | undefined;

/** 使用同一个正交相机分区取景。每行恢复视口和裁剪区，让并行预览或中止不会污染下一张。 */
export async function renderSilk(ctx: CanvasRenderingContext2D, recipe: Recipe, random: () => number, signal?: AbortSignal) {
  signal?.throwIfAborted();
  if (!shared || shared.getContext().isContextLost()) {
    shared?.dispose();
    shared = createRenderer();
  }
  const renderer = shared;
  const { width, height } = ctx.canvas;
  const scale = .64 / Math.min(width, height);
  const camera = new OrthographicCamera(-width * scale, width * scale, height * scale, -height * scale, .1, 8);
  camera.position.z = 3;
  const { scene, fabric } = silkScene(recipe, random, Math.max(width, height) <= 432);
  try {
    for (let y = 0; y < height; y += tileSize) {
      if (y) await new Promise(resolve => setTimeout(resolve, 0));
      signal?.throwIfAborted();
      const h = Math.min(tileSize, height - y);
      // 浏览器从抗锯齿画布复制图像时可能读回整个缓冲，连续底片只保留实际需要的尺寸。
      const bufferWidth = Math.min(tileSize, width), bufferHeight = Math.min(tileSize, height);
      if (renderer.domElement.width !== bufferWidth || renderer.domElement.height !== bufferHeight) {
        renderer.setSize(bufferWidth, bufferHeight, false);
      }
      for (let x = 0; x < width; x += tileSize) {
        const w = Math.min(tileSize, width - x);
        camera.setViewOffset(width, height, x, y, w, h);
        fabric.material.uniforms.pixelOrigin.value.set(x, height - y - h);
        renderer.setViewport(0, 0, w, h);
        renderer.setScissor(0, 0, w, h);
        renderer.render(scene, camera);
        if (renderer.getContext().isContextLost() || ctx.isContextLost?.()) {
          throw new Error("丝绸光影渲染中断，请降低分辨率重试");
        }
        ctx.drawImage(renderer.domElement, 0, bufferHeight - h, w, h, x, y, w, h);
      }
    }
  } finally {
    fabric.geometry.dispose();
    fabric.material.dispose();
  }
}
