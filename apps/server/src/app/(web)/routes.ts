/** 只识别公开的作品、分类和专题标识，避免路径穿越。 */
export function validSlug(value: string) {
  return value.length <= 80 && /^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(value);
}

/** 旧链接只能由浏览器读取片段，转换后不保留临时参数。 */
export function legacyPath(hash: string) {
  if (hash === "#library") return "/wallpapers";
  if (hash === "#saved") return "/favorites";
  if (hash === "#discover") return "/";
  const id = hash.slice("#wallpaper/".length);
  return hash.startsWith("#wallpaper/") && validSlug(id) ? wallpaperPath(id) : null;
}

/** 访问和分享使用同一个稳定路径。 */
export function wallpaperPath(id: string) {
  return "/wallpapers/" + encodeURIComponent(id);
}

/** 搜索可刷新，分类页内保留当前分类。 */
export function searchPath(path: string, text: string) {
  const query = text.trim().slice(0, 80);
  return path + (query ? "?" + new URLSearchParams({ q: query }) : "");
}
