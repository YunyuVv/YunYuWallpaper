/** 空值沿用当前站点。自定义图库只接受 HTTPS 根地址，避免把路径或凭据拼入公开请求。 */
export function catalogOrigin(value?: string) {
  const input = value?.trim();
  if (!input) return "";
  const invalid = new Error("NEXT_PUBLIC_WEB_CATALOG_URL 请填写 HTTPS 根地址或留空");
  if (!/^https:\/\/[^/?#@\\\s]+\/?$/i.test(input)) throw invalid;
  try {
    return new URL(input).origin;
  } catch {
    throw invalid;
  }
}

/** 在开发或构建时统一确定前台来源，切换图库不影响管理端和原生客户端。 */
export const origin = catalogOrigin(process.env.NEXT_PUBLIC_WEB_CATALOG_URL);
