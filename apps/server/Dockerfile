# 从仓库根目录构建，与本地共用工作区锁文件。
FROM node:24-bookworm-slim AS build
WORKDIR /workspace
ENV NEXT_TELEMETRY_DISABLED=1
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml ./
COPY apps/server/package.json apps/server/package.json
COPY packages/ packages/
RUN corepack enable && pnpm install --filter @wallpaper/server... --frozen-lockfile --ignore-scripts
COPY apps/server/ apps/server/
COPY version/version.json version/version.json
RUN pnpm build:server

# 只复制运行需要的文件，不把编译环境和壁纸素材带入成品镜像。
FROM node:24-bookworm-slim AS runtime
WORKDIR /app
ENV NODE_ENV=production NEXT_TELEMETRY_DISABLED=1 HOSTNAME=0.0.0.0 PORT=3000
COPY --from=build --chown=node:node /workspace/apps/server/.next/standalone ./
COPY --from=build --chown=node:node /workspace/apps/server/.next/static ./apps/server/.next/static
COPY --from=build --chown=node:node /workspace/apps/server/public ./apps/server/public
USER node
EXPOSE 3000
CMD ["node", "apps/server/server.js"]
