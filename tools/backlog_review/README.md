# Backlog Review · 回顾与对白自动回归

长期保留的开发工具，与 `tools/save_lab/` 并列。源自 `留档/astra_backlog_check/20261202_V2综合审查.zip` 的 `tests/`，原复核包不修改。

## 使用

需要 Python 3.9+ 和 Godot 4.7.2；从正式工程根目录运行，Windows 建议指定控制台版 exe：

```powershell
python tools/backlog_review/run.py "E:/hobby/Godot/Godot_v4.7.2-stable_win64_console.exe"
python tools/backlog_review/run.py "E:/hobby/Godot/Godot_v4.7.2-stable_win64_console.exe" --mode d3d12
```

Linux 使用引擎可执行文件的实际路径。默认 Headless、运行全部四套；可用 `--suite audit`、`--suite boundary`、`--suite deep` 或 `--suite pagination` 单独执行。`--timeout 300` 为每个进程的超时秒数，可以按慢速机器调整。

| 套件 | 预期通过 | 范围 |
| --- | ---: | --- |
| audit | 31 | Astra 原 25 项（加强跨会话断言）＋本次新增 6 项 |
| boundary | 37 | 自动播放、隐藏、快进、输入、切场景、存读档及已读 |
| deep | 13 | 六轮万条历史，每轮加载 39 个旧页，检查连续性、滚动锚点、重开与释放 |
| pagination | 41 | 固定两行、同步启动、中文与英文换行、组合字符、原文保全、跨页自动／快进／隐藏与替换 |

全部通过时预期共 122 项（原有 81 项继续保留）。脚本检查退出码、断言数、失败及脚本错误。控制台会显示临时工程与日志目录；请保留 `RESULT` 及错误日志供复查。Deep 统计的是引擎静态内存及含帧等待的耗时，不是进程工作集或 GPU 帧耗时。不同系统和硬件之间不要直接比较时间。

## 隔离与维护

- `tools/.gdignore` 继续隔离所有工具；不要直接把测试场景加入正式工程。运行器复制实际运行资源和脚本到全新临时工程，修改的只是副本 `project.godot`，为每个套件设置独立 HOME/APPDATA/XDG 等路径；`user://` 末级保留 `AloneLife_BacklogLab`，每套件根路径不同。测试入口核对实际工程路径和用户路径，失败即退出。临时目录和日志保留供检查，确认不需要后可手动删除。不要将它们同步到正式工程。
- 与原审查相比，统一三个套件的跨平台隔离检查；原 Audit 中滚轮静默计时改为 `Time.get_ticks_msec()`，与正式逻辑采用同一时钟，避免 Linux Headless 的 SceneTree 时间提前结束；并加强跨会话断言，新增真实午夜与异常类型、四种清空时机共六项断言。Boundary 和 Deep 的原断言数及含义不变。
- 旧审查包中的历史测试、候选代码和原始日志继续保留在 `留档/`，不把不同年代的同名测试覆盖到本工具。不替代 SaveLab 的事务写盘专项测试，也不替代 BacklogLab 的人工预览与实机性能测试。

## 固定两行自动分屏回归

原先 `show_line()` 首次等待布局帧，导致同帧快捷键可能在 `line_active=false` 时被忽略。
改为由固定场景尺寸同步计算正文宽度和高度，直接调用 RichTextLabel 排版，不再切换 `fit_content`。
Boundary 保留原来 37 项断言，仅将两处“补全当前整句”的准备步骤适配为逐页补全。
Audit 和 Deep 原样保留。新 Pagination 套件包含 8 组文本 × 4 项检查及 9 项播放状态检查。

2026-12-02 制作人 Windows 本地复测：独立 Headless Pagination 41/41，完整 Headless 与 Forward+／D3D12 各 122/122（31／37／13／41），完整运行未发现引擎错误。原始日志见 `留档/对话框自动分页回归/20261202_同步修复Windows复测/`。另保留一次原因未确认的未完成 Audit，不计作通过。
历史 81/81 只对应自动分屏前版本；当前回归以 122 项为基准。以上不替代正常游戏中的人工视觉验收。
若修改对白尺寸、主题字体或布局，请重新运行 Pagination。
