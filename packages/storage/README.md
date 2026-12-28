# 资源存储

此目录预留给共享存储模块。当前使用 Cloudflare R2，[发布工具](../../tools/publish/README.md)与 Node 服务共用 [R2 客户端](../../apps/server/src/lib/r2.ts)，Workers 通过原生绑定访问对象。对象键、发布校验与直链生成见[图库读写流程](../../docs/技术架构/服务端/README.md)。
