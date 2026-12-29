import { AwsClient } from "aws4fetch";

/** Worker 用只读凭据签发下载链接，Node 服务和远程发布工具还可用独立凭据读写对象。 */
export function r2Client() {
  const { R2_ACCOUNT_ID: account, R2_ACCESS_KEY_ID: accessKeyId, R2_SECRET_ACCESS_KEY: secretAccessKey,
    R2_BUCKET: single } = process.env;
  const originals = single || process.env.R2_ORIGINALS_BUCKET;
  const assets = single || process.env.R2_PUBLIC_BUCKET;
  if (!account || !/^[0-9a-f]{32}$/.test(account) || !accessKeyId || !secretAccessKey ||
      !originals || !assets || (!single && originals === assets) ||
      ![originals, assets].every(name => /^[a-z0-9-]{3,63}$/.test(name))) {
    throw new Error("请配置 R2 凭据和存储桶");
  }
  const client = new AwsClient({ accessKeyId, secretAccessKey, service: "s3", region: "auto", retries: 0 });
  return {
    /** 仅为已登记的受限对象签发十分钟 GET，文件流量直接交给 R2。 */
    async download(key: string, filename?: string) {
      if (!single || !/^(originals|downloads)\/[a-z0-9_/-]+(?:\.[a-z0-9]+)?$/.test(key)) {
        throw new Error("无效的下载对象键");
      }
      const url = new URL(`https://${account}.r2.cloudflarestorage.com/${single}/${key}`);
      url.searchParams.set("X-Amz-Expires", "600");
      // 仅网页保存需要附件响应，文件名由服务端生成并参与签名，避免跨域时浏览器直接打开图片。
      if (filename) {
        if (!/^[a-z0-9-]+\.[a-z0-9]+$/.test(filename)) throw new Error("无效的下载文件名");
        url.searchParams.set("response-content-disposition", `attachment; filename="${filename}"`);
      }
      const signed = await client.sign(url, { method: "GET", aws: { signQuery: true } });
      return signed.url;
    },
    /** 只向固定的 R2 账户域名发送签名请求。 */
    request(privateFile: boolean, key: string, init: RequestInit) {
      const bucket = privateFile ? originals : assets;
      return client.fetch(`https://${account}.r2.cloudflarestorage.com/${bucket}/${key}`, {
        ...init, redirect: "error",
      });
    },
  };
}
