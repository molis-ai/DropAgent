# DropAgent 日用优化交接

2026-12-12，负责人 Codex。按一骏要求提交、推到 main 后暂停。下一轮请先读[需求与 Goal Prompt](spec.md)和[分项验收记录](verification.md)。一骏尚未做最终验收。

## 从哪里继续

- 起点 `04a0b7473ac008e1eddb71e15844dc723b521248`，产品与工程检查对应 `7e8f1182de943098bcaf06bb0e58df64db9eb0c3`。本交接提交只增加文档和合成样本的界面证据。
- 本机可直接打开 `macos/dist/DropAgent Local.app`，独立标识 `local.dropagent.daily`。数据在 `~/Library/Application Support/DropAgent Local/`，请勿用于测试。无发行操作，未覆盖日常安装。App 由 Git 忽略，其他机器需在仓库根目录执行 `DROPAGENT_VARIANT=local bash macos/package-app.sh` 本地重建。
- macOS 26.3.1、Swift 6.2.4、arm64 调试构建，约 21 MiB。Info.plist 校验和 `codesign --verify --strict --deep` 通过，签名为 adhoc，主程序 SHA-256 为 `21f631be2923ed849585d91500c5c2091a9c1b7070d2879f7dea6f5206b428a0`。
- 用户正在使用机器。默认全程后台、低优先级、逐项运行，禁止激活应用和抢键鼠。不启动日常 Chrome，不改系统剪贴板，每个测试都新建独立空目录并使用合成数据。测试结束后只回收确认归属于该批的进程和临时文件。本轮测试实例和子进程已退出，旧 Review 试用包已清除，本轮末尾另清理约 353 MiB 测试目录。dist 只保留 Local.app。

## 已经解决的关键问题

| 路径 | 修改与复查入口 |
| --- | --- |
| 启动、持久化与导出 | 修复保存面板返回时递归唤起导致的崩溃。重复启动按工作区互斥，中断任务恢复为可重试记录。架子、偏好、剪贴板、编辑失败可见，能重试或另存草稿。查 AppDelegate、ShelfStore、StageEdit 和 AppSession+Storage |
| 收集、预览、选择 | 大文件复制和探测移出主线程。修复剪贴板误删其他分组、自动暂存与手动粘贴重复、异步回调覆盖选择、换选后仍执行旧确认。修复窄窗口按钮裁切、目录重叠、隐藏控件抢焦点和权限页持续轮询 |
| 网页、任务和结果 | 网页正文未就绪时先等待，取消后立即重试可用。固定任务执行者，校验命名文件、JSON 结构、完成回执和已有产物，失败后可找回同名新文件。支持多选导出、重名编号、再次上架。查 JobService、RecipeOutput 和 FileDelivery |
| 运行时与终端 | 处理探测错误、重试、超时和进程组回收。实际执行范围按引擎展示。真实终端传入副本，保留连续会话和显式结束入口。没有扩大批准权限。查 AgentProcess、AgentService、TerminalHostView、TUIService |

## 已核验的范围

- 最新内核 `cd macos && swift run --jobs 1 DropAgentCheck` 通过，含真实 Vision、PDFKit 和回环网页。异常 PDF 的解析日志来自故意损坏的样本。未读取前台浏览器。本地包由 `swift build --jobs 1 --configuration debug --product DropAgent` 构建。
- 同一包依次完成后台 `--e2e --stability-only`、`--e2e --workbench-only --idle-sample`、`--e2e --ui-only`、`--e2e --wheel-only`、`--preview`，均另带 `--background`。每轮独立根。58 张预览已生成，日志无窗口激活、跳过、延后或超时。轮盘只验离屏路由和交付。此前前台版本跑过 `--panel-only`、完整 `--e2e` 和独立测试浏览器 `--capture`。完整 E2E 的桩不计模型结果。
- 最新包通过真实 Codex 13 项动作与场景，含四种抽取模式、翻译、脱敏、自定义动作、整合及 PDF、OCR、剪贴板串联。回查了 4 份原件、14 个结果和 13 份提示词。另验直接引语和真实 WebKit 抓取中取消、重试后转 Markdown。真实 Codex、Grok 两轮 PTY 及 Grok 摘要来自较早实操，末版另测合成 PTY 重连与子进程退出。Claude 隔离调用提示登录，CodeBuddy 仅探测到交互入口，Gemini、OpenCode、Cursor、Kimi、Qwen 未发现。
- 真实接收覆盖独立 AppKit 进程和较早的无窗口 Chromium 本地文件控件。没有对外上传。最新包 480017 字节正文在跨进程接收端一致。120 次剪贴板变化后保留 10 条，静置 20.19 秒耗用 0.10 秒 CPU。独立剪贴板 480 次更新后会话已释放。200 份 4 KiB 文件的三轮导入中位数由 3.154 秒降至 0.209 秒。只代表短时对照。
- 证据见[提取后结果](evidence/pdf-result.png)、[中断恢复](evidence/interrupted.png)、[英文窄窗](evidence/narrow-en.png)、[深色工作台](evidence/workbench-dark.png)。这些来自离屏渲染，普通位图可能遗漏 PDFKit 图层。已另核对挂载页面和正文。真实屏幕观察见验收记录。

## 暂停点和接续顺序

1. 无需前台时可先复测末版 Grok 摘要与独立 Chromium 的文件接收。暂停前没有重跑这两项。浏览器只用专用测试引擎、独立资料和回环接收页。主机负载曾使合成命令首行延迟 16.9 秒，出现过一次失败。原检查未改重跑通过，随后已补探测重试回归。保留原断言，验收时查真实文件、清单与日志。
2. 约定可用前台的时段后，优先复测真实保存选择器返回。此前曾成功保存后崩溃，修复后已跑 32 次被动获焦和同名导出，但未再次弹出系统选择器。随后执行[前台清单](verification.md#留给可占用前台的时段)，含访达到桌面、文本编辑和浏览器实际手拖，系统权限恢复、全局快捷键、中文输入法、多屏、睡眠唤醒和长期常驻。
3. 扫描 PDF 无文本层时仅提示，按当前约定不对扫描页 OCR。其他真实引擎需相应安装与授权。保留无 Agent 路径，不能把登录失败、离屏回归、桩或程序化接收算作本人验收。推送后的远端 CI 另查，本次按指示暂停，不启动下一轮。
