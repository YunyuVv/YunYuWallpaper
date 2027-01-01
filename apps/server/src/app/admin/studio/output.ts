import { paint } from "./engine";
import { dimensions, styles, type Recipe } from "./model";

/** 文件名标明构图和种子，作为上传队列中可修改的初始标题。 */
export function title(recipe: Recipe) {
  return styles[recipe.kind].name + " " + String(recipe.seed).padStart(6, "0");
}

/** 逐张创建高清画布并在编码结束后立即释放，下载原图不受上传大小限制。 */
export async function renderFile(recipe: Recipe, edge: number, format: "jpeg" | "png", signal?: AbortSignal) {
  const canvas = document.createElement("canvas");
  try {
    await paint(canvas, recipe, edge, signal);
    signal?.throwIfAborted();
    const blob = await new Promise<Blob | null>(resolve => canvas.toBlob(resolve, "image/" + format, 0.96));
    if (!blob || !blob.size || canvas.getContext("2d")?.isContextLost?.()) {
      throw new Error("当前浏览器无法导出该尺寸，请降低分辨率");
    }
    return new File([blob], title(recipe) + (format === "png" ? ".png" : ".jpg"), { type: blob.type });
  } finally {
    canvas.width = canvas.height = 0;
  }
}

/** 在本机保存高清图或可重放的参数，下载开始后回收临时地址。 */
export function download(file: Blob, name: string) {
  const url = URL.createObjectURL(file);
  const link = document.createElement("a");
  link.href = url;
  link.download = name;
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 30000);
}

/** 本机图片带实际尺寸，入库时保持标题简短。 */
export function downloadImage(file: File, recipe: Recipe, edge: number) {
  const { width, height } = dimensions(recipe.frame, edge);
  download(file, file.name.replace(".", "-" + width + "x" + height + "."));
}
