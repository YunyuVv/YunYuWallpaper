---
name: ui-ux-pro-max
description: 查询项目内的界面设计资料，用于配色、排版、布局、可访问性和 SwiftUI 或 Next.js 界面设计评审。
---

# UI UX Pro Max

从仓库根目录用 Python 3 运行本地搜索。按任务选择领域或技术栈，优先使用英文关键词匹配资料。

```sh
python3 .agents/skills/ui-ux-pro-max/scripts/search.py "minimal" --domain style -n 3
python3 .agents/skills/ui-ux-pro-max/scripts/search.py "navigation" --stack swiftui -n 3
python3 .agents/skills/ui-ux-pro-max/scripts/search.py "image" --stack nextjs -n 3
```

- 用 `--help` 查看可选领域和技术栈，用 `--json` 输出结构化结果。
- macOS 客户端结合 [SwiftUI 技能](../swiftui-expert-skill/SKILL.md) 和 [macOS 开发指南](../../../apps/macos/AGENTS.md) 评估建议。
- 搜索结果作为设计参考，遵循当前平台的交互习惯和项目约定。
