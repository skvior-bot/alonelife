# AloneLife

独立开发中的 Godot 4.7.2 / 2D 双层单人游戏。

- **外层《独居生活》**：安排创作者的日常、学习、阅读、社交与游戏开发，通过统一的四槽事件管理器推进生活时间。
- **内层《孤独之旅》**：扮演殇可，在「我动，然后世界动」的 AF（动作帧）规则下探索、对话与战斗。

完整规则、剧情与数值设定以 `doc/` 中的六份正式设计文档及作者最新拍板为准。

## 快速启动

使用 Godot 4.7.2 打开 `project.godot`，等待资源导入完成后按 `F5` 运行。

存档、设置和永久已读记录保存在 `user://`。存档隔离测试入口：`tools/save_lab/run.py`。

回顾分页手动与性能测试入口：在独立工程副本及独立 `user://` 环境下打开 `scenes/backlog_lab.tscn`，按 `F6` 运行当前场景。

回顾与对白自动回归：`python tools/backlog_review/run.py <Godot控制台可执行文件路径>`（默认 Headless，Windows 可加 `--mode d3d12`；Audit／Boundary／Deep／Pagination 共 122 项，单测分屏使用 `--suite pagination`；详见工具目录 README）。存档专项 SaveLab 继续保留。

## 工程目录

| 路径 | 用途 |
| --- | --- |
| `doc/` | 正式游戏设计文档 |
| `data/` | 剧情与游戏配置 |
| `scenes/` | 游戏场景与 UI |
| `scripts/` | 游戏逻辑与管理器 |
| `assets/`、`fonts/`、`audio/` | 美术、字体及音频资源 |
| `tools/` | 可重复使用的辅助工具与隔离测试（SaveLab、Backlog Review 等） |
| `留档/` | 历史审查原始报告、候选版本、日志和备份（本地保留） |
| `AGENTS.md` | AI 协作规范与开发保护约定 |
