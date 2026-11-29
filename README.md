# AloneLife

独立开发中的 Godot 4.7.2 / 2D 双层单人游戏。

- **外层《独居生活》**：安排创作者的日常、学习、阅读、社交与游戏开发，通过统一的四槽事件管理器推进生活时间。
- **内层《孤独之旅》**：扮演殇可，在「我动，然后世界动」的 AF（动作帧）规则下探索、对话与战斗。

> 完整规则、剧情与数值设定以 `doc/` 目录下的六份正式设计文档及作者最新拍板为准。

---

## 快速启动

1. 使用 **Godot 4.7.2** 打开工程根目录的 `project.godot`。
2. 等待资源导入完成后，按 `F5` 运行主场景 `scenes/main_menu.tscn`。
3. 全局 Autoload：`SaveManager`、`SettingsManager`、`UIManager`、`GameSession`、`StoryReadHistory`
   （存档与设置默认写入 `user://`，已读记录暂存于内存）。
4. 存档隔离测试入口：`tools/save_lab/run.py`（创建独立工程与独立用户目录进行测试，不触碰真实 `user://`）。

---

## 仓库与发布

- 代码仓库：<https://github.com/skvior-bot/alonelife>
- 试玩包：<https://github.com/skvior-bot/alonelife/releases/tag/v0.1.0-alpha.1>（Windows x86_64）
- **不入库的目录**：`ref/`（作者原稿与手绘参考）、`留档/`（阶段备份）、`tools/Godot_Linux/`（引擎下载包）、`.godot/`（导入缓存）。这些只在本地保留，已在 `.gitignore` 中排除。

---

## 工程目录导航

```text
Alonelife/
├── project.godot          # Godot 工程配置与主场景入口
├── README.md              # 工程说明与目录导航（本文件）
├── AGENTS.md              # AI 协作规范与界面保护红线
├── doc/                   # 正式游戏设计文档（01_内层.md ~ 06_道具.md）
├── ref/                   # 作者手绘、草图与原始参考资料
├── data/                  # 剧情与游戏配置数据（如 data/story/prologue.json）
├── scenes/                # 主菜单、设置、存档、对话与序章场景
├── scripts/               # 场景脚本、管理器与公共 UI 导航工具
├── assets/                # 头像与 UI 样式/图标资源（assets/ui/icons、styles）
├── audio/                 # 音频总线布局（default_bus_layout.tres）与音效/BGM
├── fonts/                 # 项目字体资源
├── tools/                 # 辅助工具与存档测试实验室（save_lab）
└── 留档/                  # 历史阶段快照与备份归档
```



## 核心文档索引

- **设计蓝图**：`doc/01_内层.md` 至 `doc/06_道具.md`
- **AI 协作红线**：`AGENTS.md`（弹窗防误触、Tab 缩进与修改边界）



## 当前开发进度

### 已实现的基础系统

- 主菜单、设置面板、存档菜单与统一 UI 导航。

- SaveData V2 存档结构、事务式写盘、备份恢复与旧档兼容。

- GameSession 游戏会话、新游戏与序章入口恢复。

- DialogueBox V2：头像、名牌、打字机、鼠标及键盘推进。

- 有无头像时保持正文与工具栏位置稳定。

- 对话框 Theme / Styles 资源统一管理。

- Next 箭头与正文边框联动的悬停反馈。

- DialogueController V1：连续对白播放与结束信号。

- JSON 剧情数据 V1：读取、字段校验与头像资源加载。

- 自动播放：独立计时、手动推进兼容、动态 Tooltip、SVG 状态切换与快捷键处理。

- 对话工具栏公共样式及动态提示绑定机制。

- 稳定剧情 ID、对白 ID 与重复 ID 校验。

- StoryReadHistory 已读记录管理器及当前对白已读查询接口。

  

### 当前开发阶段

正在建设剧情演出基础设施。

序章已支持从 JSON 文件读取测试对白。自动播放与已读识别的基础功能已经实现，目前正在准备接入快进系统。

已读记录暂存于内存，尚未实现跨游戏启动的持久化。



### 后续开发方向

- 快进系统与未读剧情保护。
- 快进文字速度与剧情演出速度调节。
- 已读记录持久化。
- 对话历史记录与隐藏对话框。
- 角色头顶悬浮对话框。
- 剧情进度与存档联动。
- 设置面板的声音、画面、文字分类。
- 正式序章演出与游戏核心玩法。

具体设计以正式策划文档及制作人最新确认结果为准。
