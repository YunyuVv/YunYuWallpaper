import { AwsClient } from "aws4fetch";

/** 仅供 Node 服务和本地上传工具使用，Workers 直接读取桶绑定。 */
export function r2Client() {
  const { R2_ACCOUNT_ID: account, R2_ACCESS_KEY_ID: accessKeyId, R2_SECRET_ACCESS_KEY: secretAccessKey,
    R2_ORIGINALS_BUCKET: originals, R2_PUBLIC_BUCKET: assets } = process.env;
  if (!account || !/^[0-9a-f]{32}$/.test(account) || !accessKeyId || !secretAccessKey ||
      !originals || !assets || originals === assets ||
      ![originals, assets].every(name => /^[a-z0-9-]{3,63}$/.test(name))) {
    throw new Error("请配置 R2 凭据和两个独立的桶");
  }
  const client = new AwsClient({ accessKeyId, secretAccessKey, service: "s3", region: "auto", retries: 0 });
  return {
    /** 只向固定的 R2 账户域名发送签名请求。 */
    request(privateFile: boolean, key: string, init: RequestInit) {
      const bucket = privateFile ? originals : assets;
      return client.fetch(`https://${account}.r2.cloudflarestorage.com/${bucket}/${key}`, {
        ...init, redirect: "error",
      });
    },
  };
}
