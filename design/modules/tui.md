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

终端仅支持 Codex、Claude Code、Gemini CLI。使用各自的交互入口，不追加免审批选项。BYOK 原生对话不创建终端进程。

## 调用

`Agent.ensureInteractiveSession` 确认可执行文件并准备隔离目录。使用 `Shelf.markSent` 一次确认整批。启动失败由 App 调 `revertSend`，保留未送达输入，同时保护用户已写的新草稿。收起工作台只隐藏。结束会话和退出 App 时关闭 PTY，并回收本次启动且已确认归属的子进程。已有会话时不允许静默切换底层命令。

## 失败

没有 TUI、可执行文件不存在或不可执行、材料为空：抛错，条目保持 idle，App 说人话。先确认可执行文件，再复制并标 `.sent`。
