# 执行来源与运行时

包：`MolisDropRuntime`

## 做什么

发现 Codex、Claude Code、Gemini CLI，提供隔离信息和执行配置。另定义 `ModelExecution`、`ModelMessage`、`ModelReply`，供 Job 向 App 装配的 BYOK 执行方提交数据。

探测在后台运行，命令帮助读取有超时和大小上限。命令异常退出时不解析报错中的参数名。当帮助正文写在标准输出时不拼接警告。未取得有效帮助时允许手动重新检测，初次等待上限 8 秒，主动重试所选命令的帮助最多等 24 秒。动作确认时记住执行器，启动时执行器已改变就要求重新确认。项目指令和配置用 `AgentMaterialName` 产生普通文件名，由 Job 和 TUI 在各自的副本目录处理。权限文案要区分工具的联网请求、模型服务连接与真实终端会话。

## 不做什么

不持有架子，不写 Jobs 目录，不解析终端。模型密钥和原生网络只由 App 宿主管理。

## Public

```text
discover() / recipePresence() -> AgentPresence
  // 明确选中的三家 CLI 之一且具备无界面入口
  // 否则 .none

tuiPresence() -> AgentPresence
  // 所选 Runtime，或 .none

installedEngines() -> [AgentPresence]
  // 已安装的三家 CLI

isolationCopy(for presence) -> String   // 只转述 IsolationGrade.spokenFact，不许营销升级

run(workdir: URL, promptFile: URL, isolation: Isolation) async throws -> AgentRunResult

ensureInteractiveSession() throws -> SessionHandle  // 给 TUI 模块
```

没有二进制：对应 Presence == `.none`。Job.start 必须 `recipePresence.executable != nil`；TUI.send 必须 `tuiPresence.executable != nil`。禁止自行 PATH 乱猜两套逻辑。

## Recipe 跑法

- 按 PATH、常见安装目录和用户指定的同名可执行文件探测。未选择时不自动启用。
- 终端与非交互动作分别核实能力。选中 BYOK 时不派发给 CLI。
- 没有可收口入口：`recipePresence == .none`，不许解析 TUI、不许模拟按键、不许假装完成。
- 隔离：能证明官方工作区限制在生效，才允许 UI 写「Workspace Sandbox」；否则写「未确认工作区限制，仍在副本目录跑」。TUI / CLI 发送档才写「在终端执行，不是副本沙箱」。
- 不把用户全局 MCP/Hooks 带进 Recipe 跑法（能关就关；关不掉要在文案里说实话）。

## 扩展

新增模型走 Prologue 支持的协议及明确的服务端点。用户自定义动作只提供任务指令。
