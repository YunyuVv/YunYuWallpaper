# Cloudflare Workers

从仓库根目录使用 pnpm 安装锁定的依赖。构建与预览命令只针对 [apps/server](../../apps/server/)，不调用部署命令。

```sh
pnpm install --frozen-lockfile --ignore-scripts
pnpm build:cloudflare
pnpm --filter @wallpaper/server preview:cloudflare
```

在预览输出的本地地址访问 `/api/v1/health`。Workers 配置放在 [wrangler.jsonc](../../apps/server/wrangler.jsonc)，构建适配放在 [open-next.config.ts](../../apps/server/open-next.config.ts)。若修改 Worker 名称，同时修改自引用服务名。当前健康检查无需生产密钥。

扩展前核对 [OpenNext 的 Next.js 支持范围](https://opennext.js.org/cloudflare)，数据库连接和存储绑定按部署环境配置。

## 图库配置

- `wrangler.jsonc` 的 D1 ID 是本地占位值。正式使用前配置实际的 `DB`、私有桶 `ORIGINALS` 和公开桶 `PUBLIC_MEDIA`，分别核对环境及 [0001 至 0004 的 D1 迁移状态](../../apps/server/db/README.md)。服务不会自行建表。两桶必须独立。
- 设置 `MEDIA_BASE_URL` 为公开桶 HTTPS 域名。使用 Worker secret 配置 `PUBLISH_TOKEN`，避免将令牌放进 Wrangler 配置。启用网页后台时单独配置 Worker secret `ADMIN_PASSWORD`（至少 16 位随机密码）。Worker 通过绑定读写对象，无需 S3 密钥。生产使用 HTTPS，本地预览可用 `http://localhost` 加端口。
- 本地开发和发布演练见[服务端说明](../../apps/server/README.md)。生产构建禁用本地文件读取接口。
