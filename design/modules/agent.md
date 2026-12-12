# 模块：Agent

包：`DropAgentAgent`

## 做什么

发现本机 CLI、给出隔离档文案、产出「怎么跑」的执行配置。Recipe 和发送都跟芯片。预置 TUI：Grok / Claude / Gemini / OpenCode / Cursor CLI / Codex / Kimi Code / CodeBuddy / Qwen Code。设置里可输入命令名或添加自定义 Runtime。没有可收口 Job 入口的引擎，`recipePresence` 为 `.none`。

探测在后台运行，命令帮助读取有超时和大小上限。命令异常退出时不解析报错中的参数名。当帮助正文写在标准输出时不拼接警告。未取得有效帮助时允许手动重新检测，初次等待上限 8 秒，主动重试所选命令的帮助最多等 24 秒。动作确认时记住执行器，启动时执行器已改变就要求重新确认。项目指令和配置用 `AgentMaterialName` 产生普通文件名，由 Job 和 TUI 在各自的副本目录处理。权限文案要区分工具的联网请求、模型服务连接与真实终端会话。

## 不做什么

不持有架子。不写 Jobs 目录（cwd 由 Job 传入）。不解析 TUI 帧。不接云端 API Key、不接 Ollama。

## Public

```text
discover() / recipePresence() -> AgentPresence
  // 芯片 Runtime 且 --help 能证明无界面入口（纯 CLI 本身可收口）
  // 否则 .none

tuiPresence() -> AgentPresence
  // 所选 Runtime，或 .none

installedEngines() -> [AgentPresence]
  // 预置已装 ∪ 自定义且可执行

isolationCopy(for presence) -> String   // 只转述 IsolationGrade.spokenFact，不许营销升级

run(workdir: URL, promptFile: URL, isolation: Isolation) async throws -> AgentRunResult

ensureInteractiveSession() throws -> SessionHandle  // 给 TUI 模块
```

没有二进制：对应 Presence == `.none`。Job.start 必须 `recipePresence.executable != nil`；TUI.send 必须 `tuiPresence.executable != nil`。禁止自行 PATH 乱猜两套逻辑。

## Recipe 跑法

- 探测：`PATH` 与 `~/.grok/bin`、`~/.local/bin`、`~/.opencode/bin`、`~/.cursor/bin`、`~/.kimi-code/bin`、WorkBuddy.app 内置 CLI 等，再设置里用户指定 / 自定义命令。文件名 `agent` 用 `--help` 区分 Grok Build 与 Cursor CLI；不要把 `~/.grok/bin/agent` 认成 Cursor。
- Recipe 跟 `tuiPresence` 同一 Runtime。优先官方非交互入口（`codex exec`、`grok --prompt-file` / `--single`、`claude -p/--print`、`opencode run`、Cursor / CodeBuddy `-p/--print`、Gemini / Kimi / Qwen `--prompt`），以本机 `--help` 为准。cwd = `work/`。不传 `--auto` / `--yolo` / `--dangerously-skip-permissions`。
- 没有可收口入口：`recipePresence == .none`，不许解析 TUI、不许模拟按键、不许假装完成。
- 隔离：能证明官方工作区限制在生效，才允许 UI 写「Workspace Sandbox」；否则写「未确认工作区限制，仍在副本目录跑」。TUI / CLI 发送档才写「在终端执行，不是副本沙箱」。
- 不把用户全局 MCP/Hooks 带进 Recipe 跑法（能关就关；关不掉要在文案里说实话）。

## 扩展

新预置 = `AgentEngine` 加一家。自定义 = `AgentSettings.customRuntimes`。Job 签名不变。芯片同时决定终端和快捷动作。
