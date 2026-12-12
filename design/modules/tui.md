# 模块：TUI

包：`DropAgentTUI`

## 做什么

把选中条目的**副本路径**和用户输入框里的字，投进本机 Agent 的交互式会话。面板底部嵌入 PTY 只是显示该会话，不另开桌面窗口。

## 不做什么

不 OCR、不解析 TUI 画面、不模拟鼠标点终端菜单。不把用户原件路径打进会话。不在无 Agent 时假装成功。

## Public

```text
send(itemIDs: [ItemID], text: String, sessionDirectory: URL?, extraFiles: [URL], expectedRuntime: AgentPresence?) throws -> PreparedTUISend
revertSend(itemIDs: [ItemID])
```

PTY 由 App 的 `TerminalHostView` 嵌进「终端」Tab，不在本包。`text` 可为空：只把文件副本路径作为材料送入（用户「拖到下面」没打字）。

每次投递先核实选定的 Runtime 和整批材料、结果，再将实际内容复制到 `TUIInbox/<id>/session`。会话内重发同名文件时，只复用内容相同的独立文件。其余同名文件编号，保留前一轮。对自动加载的项目规则文件使用材料别名，发给 Agent 的清单只有相对名称。文件不可用时整批失败，不提前标成已发送。

终端引擎由 `Agent.tuiPresence` 决定。TUI（Grok / Claude / Gemini / OpenCode / Cursor CLI / Codex / Kimi Code / CodeBuddy / Qwen Code / 自定义 TUI）把副本路径和文本送进交互会话。自定义纯 CLI 在默认 shell 里发出译好的命令，不假装内嵌 Agent 画面。隔离 home：Codex 用 `CODEX_HOME`，Grok 用 `GROK_HOME`（拷 `auth.json`；首次种子 `config.toml` 可带用户已确认的 `privacy_banner_acked`，不拷 MCP / 用户自己的 always-approve），Claude 用 `CLAUDE_CONFIG_DIR` + 空 MCP，OpenCode 用空的 `OPENCODE_CONFIG_DIR`。各家使用独立的 HOME，只传必要的进程环境。Kimi / CodeBuddy / Qwen / Cursor 不迁移个人配置。Codex 探测支持后启用 --no-daemon，避免关闭会话后仍有后台服务。不加载用户全局 MCP / Hooks。预置 TUI 启动带各家自动批准 flag，见 `specs/tui-always-approve/spec.md`。Recipe 不加。

## 调用

`Agent.ensureInteractiveSession` 确认可执行文件并准备隔离目录。使用 `Shelf.markSent` 一次确认整批。启动失败由 App 调 `revertSend`，保留未送达输入，同时保护用户已写的新草稿。收起工作台只隐藏。结束会话和退出 App 时关闭 PTY，并回收本次启动且已确认归属的子进程。已有会话时不允许静默切换底层命令。

## 失败

没有 TUI、可执行文件不存在或不可执行、材料为空：抛错，条目保持 idle，App 说人话。先确认可执行文件，再复制并标 `.sent`。
