# DropAgent

[![Check](https://github.com/molis-ai/DropAgent/actions/workflows/check.yml/badge.svg)](https://github.com/molis-ai/DropAgent/actions/workflows/check.yml)
[![Release](https://img.shields.io/github/v/release/molis-ai/DropAgent)](https://github.com/molis-ai/DropAgent/releases/latest)

**菜单栏上的 Agent 置物架。** 把 PDF、截图或网页先放着，需要时在副本上处理，新文件出现在结果区，拖走就行。原件一个字节都不动。

A macOS menu bar shelf for the coding agent you already have. Stage first, run on a copy, drag the new file out.

![深色工作台：左侧是材料与剪贴板目录，右侧预览选中的 Markdown，底部常驻动作栏](docs/readme/workbench-dark.png)

已发布 **0.2.0**。[下载 macOS 安装包](https://github.com/molis-ai/DropAgent/releases/tag/v0.2.0)（macOS 14+，Apple Silicon）。

## 为什么要有这么个东西

你已经装了 Codex / Claude Code / Gemini CLI，它们很能干——前提是**有一个项目目录**。

手上这份东西却往往不是项目：一份报价 PDF、一张聊天截图、一篇要读的网页。为了让 Agent 碰它，你得临时找个目录把文件拷进去、开终端、`cd`、把「要什么、写到哪」讲清楚，跑完还得确认它没顺手改了原件。本来十几秒的事摊成几分钟，而且每来一份文件就重来一遍。

DropAgent 把这几分钟压回菜单栏上的三步。

### 1 · 放进来，可以先不跑

拖到菜单栏图标、拖进面板任意处，或者 ⌃⌥A（前台选中的文件）、⌃⌥W（当前网页）、⌘V（剪贴板）。启用剪贴板观察后，在 Finder 里复制的本地文件也会加入架子。

加入时 DropAgent 会把材料**复制**进自己的工作区。对于可长期访问的本地文件，它还会记录 SHA-256 供日后核对。之后所有动作只碰副本。放着不跑也行——架子本来就是拿来放东西的。

### 2 · 动手之前，先看清楚它要干什么

点「总结」这类动作，面板下方先摊开这次的四件事：**读什么、写到哪、是否联网、隔离是哪一档**，以及会生成的文件名。你点「开始处理」它才开始。

![确认页：总结文件・中・500 字，下方列出读取、写入、网络、隔离四项事实](docs/readme/workbench-confirm.png)

注意上图写的是「未确认工作区限制，仍在副本目录跑」，而不是某个听起来很安全的词。探测不到就照实说，不会把没验证过的限制包装成沙箱。

### 3 · 结果是一个新文件，拿走就是

![结果页：材料里的 PDF 原封不动，生成结果里多出 pdf.md，右上角是复制文件与用作材料](docs/readme/workbench-result.png)

新文件出现在左侧「生成结果」，原材料还在「材料」里。可以「对照原文」左右并排看，可以「复制文件」，可以直接拖到 Finder、桌面、上传框、邮件附件或聊天窗口，也可以「用作材料」接着跑下一轮。

按住 ⌘ 点选多份结果，可以一起复制、拖出、用作材料或选择「导出到…」。遇到同名文件会保留原文件，给新文件加编号。导出成功后可以点「在访达中显示」定位新文件。用作材料会新建一份独立副本，删掉上一轮结果不会影响这一轮。

对有校验记录的本地原件，跑完后 DropAgent 会再算一次哈希。真变了，这条结果标成失败并写明「原件中途变了，结果按副本做的」，不会假装成功。

成功长这样：**原件没动，材料和结果都在，两边都能直接读。**

## 拖着文件不放，轮盘会来找你

![六瓣轮盘浮在深色桌面上：加入材料、发给终端、总结、提取信息、翻译、转 MD，总结一瓣高亮](docs/readme/workbench-wheel.png)

菜单栏图标很小，全屏时还会整条藏起来。所以拖动文件时指针旁会浮出六瓣轮盘：加入材料、发给终端、总结、提取信息、翻译、转 MD。

圆心是空的——不想选就停在中间，拖出外圈即消失。轮盘避开屏幕顶部的标签栏，不挡浏览器拖标签。设置 → 外观可以整个关掉；关掉之后菜单栏图标和面板照常接拖入。

## 没有 Agent 也能用起来

图片和 PDF 的「提取文字」是**本机**做的：图片走 Vision OCR 生成 `ocr.md`，PDF 走 PDFKit 抽出可选中文字生成 `pdf.md`。不需要任何 CLI，不联网。扫描件 PDF 会明说没有可选中的文字，不会假装 OCR 过了。

没装可用 CLI 的时候，DropAgent 不会偷偷调云端 API。架子仍然可以暂存、预览和拖出。

要终端 Agent 的六个动作，产出都是新文件：

| 动作 | 新文件 | 说明 |
| --- | --- | --- |
| 总结 | `summary.md` | 可选短 200 字 / 中 500 字 / 长 1000 字 / 提纲 |
| 抽取 | `extracted.json` | 可选要点、待办、引用与数据、全量 JSON |
| 翻译并保留格式 | `translated.md` | |
| 脱敏 | `redacted.md` | |
| 转 Markdown | `converted.md` | |
| 整合 | `brief.md` | 至少两份材料 |

结果重名会变成 `brief 2.md`。「整合」必须交出合成稿：Agent 只回一句「已把三份材料整合完成」会判为失败，不会当成结果。

预置 Runtime：Grok、Claude、Gemini、OpenCode、Cursor CLI、Codex、Kimi Code、CodeBuddy、Qwen Code。设置里也可以填命令名或直接选可执行文件，添加自定义 Runtime。

## 隔离档位照实说

动作确认页显示执行者、提供的材料副本、写入范围和工具联网状态。

| 场景 | 说明 |
| --- | --- |
| Codex 支持工作区沙箱参数 | 请求 Workspace Sandbox，限制由执行器提供。联网一栏显示请求开启或关闭 |
| 其他未确认的执行器 | 在副本目录执行。对该目录之外的写入和联网权限不做保证 |
| 「对话」和轮盘的「发给终端」 | 真正的终端会话，按选用的命令说明自动批准行为和权限范围 |
| PDF 和图片提取文字 | 本机执行，无需 Agent 和网络 |

使用 CLI 时，材料内容可能发送至该 CLI 的模型服务。工具联网请求不控制模型连接。私密材料可只用本机文字提取。

不论哪一档，DropAgent 自己都不覆盖原文件、不把结果写回原路径、不加载你的全局 MCP / Hooks / 项目规则。材料副本在 `~/Library/Application Support/DropAgent/Inbox/`，结果在 `Jobs/`，位置可以在设置里改。

## 终端对话的权限和退出

![对话页：结果预览下方是终端会话，底部写着「发给 Grok 是终端会话，不是副本沙箱」](docs/readme/workbench-terminal.png)

「对话」打开真实的终端会话。投递的是副本，终端可能读写副本目录以外的文件，也可能联网。终端里的对话不会自动成为结果文件。收起后可以回到原会话追问。切换执行器前请点「结束会话」，确认没有需要保留的任务。

预置终端按已有命令行选项运行。Codex 使用 `--ask-for-approval never`，Claude 使用 `--permission-mode bypassPermissions`，Gemini、Cursor、Kimi 和 Qwen 使用 `--yolo`。送入前请查看终端旁的批准与权限说明。面板快捷动作先确认，轮盘动作瓣松手后按默认选项直接运行。

## 预览和使用剪贴板历史

![剪贴板预览：选中一条历史记录，右侧显示全文，右上角是复制与加入材料](docs/readme/workbench-clipboard.png)

剪贴板历史默认就在目录里。点一条只是预览——不改系统剪贴板，也不进材料。要处理时按「加入材料」，才复制一份进来。

历史最多保留最近 10 条。单条文字上限 256 KiB，图片上限 8 MiB。超限时跳过记录，仍可在内容留在剪贴板时直接粘贴。多选文字后可以合并复制，混合类型可以复制为文件。整段是单个网址时才按链接抓取。网址后面另有备注时，整段作为文字保留。

设置可暂停剪贴板记录和复制文件自动暂存。重新启用后从下一次变化开始，不补录关闭期间的内容。对标明保密、临时或自动生成的内容会跳过记录，未标记的敏感文本仍有被保存的可能。

## 失败时如何继续

- 网页还在抓取时，轮盘会等正文。登录页或网络问题会保留可用部分。可以重试，或从浏览器复制正文后再处理。
- 未保存的副本会保留在当前会话，请先恢复目录权限或磁盘空间，再点重试。也可以点「另存草稿…」保存到新的子文件夹。不要强退有未保存更改的应用。
- 执行中断后重新打开，材料会解除锁定。点「返回材料重试」可重新选择动作。任务已失败但留下有效产物时可以直接取走。中断时尚未核实的文件仍在任务目录内，可点「查看任务文件夹」检查并另存。
- 导出只会创建新文件。隐藏列表项会保留磁盘副本，删除结果会清理这次任务的目录。请先取走需要的文件，特别是未完成的草稿。

## 和你现在的做法比

| 你现在可能这么干 | 这里怎么处理 |
| --- | --- |
| 把文件丢进某个 git 项目，让 Agent 直接改 | 复制进一次性任务目录；提示词里不写原件路径；跑完校验原件哈希 |
| 用 Yoink / Dropover 暂存 | 架子照样暂存，但可以就地选动作，结果作为新文件拿走 |
| 在终端里对着原路径开工 | 动作都在副本里跑；真要用终端时，界面明写「不是副本沙箱」 |

## 安装

### 下载安装包

1. 从 [v0.2.0 Release](https://github.com/molis-ai/DropAgent/releases/tag/v0.2.0) 下载 `DropAgent-v0.2.0-macos-arm64.zip`。
2. 解压，把 `DropAgent.app` 拖进「应用程序」，然后打开。安装包不需要 Xcode 或 Swift。
3. 点菜单栏的 DropAgent 图标，从「试用示例 PDF」开始。设置 → 使用指南可以随时再试一次。

要求 macOS 14 或更新版本、Apple Silicon（M 系列）Mac，本次二进制不支持 Intel。

v0.2.0 是 adhoc 签名，尚未经过 Apple 公证。若系统拦截，确认下载自本仓库后，按 [Apple 的说明](https://support.apple.com/zh-cn/102445)，在尝试打开后前往「系统设置 → 隐私与安全性 → 仍要打开」。不需要关闭系统整体安全保护。

**第一次跑通不需要任何 Agent**：拖一张截图或一份可选中文字的 PDF 进架子 → 点左侧文件看内容 → 点「提取文字」→ 确认范围 → 「生成结果」里出现 `ocr.md` 或 `pdf.md`，拖走。

### 独立本地试用

在仓库根目录执行以下命令。Local 使用独立应用标识和临时签名，不查询发行证书，不替换其他安装。数据保存在 `~/Library/Application Support/DropAgent Local/`。首次打开后可直接试用示例 PDF。

```bash
DROPAGENT_VARIANT=local bash macos/package-app.sh
open "macos/dist/DropAgent Local.app"
```

### 从源码构建

需要 macOS 14+ 和 Swift 6 工具链（Xcode 或 Command Line Tools）。在仓库根目录：

```bash
bash macos/package-app.sh
```

```bash
open macos/dist/DropAgent.app
```

有 Developer ID 就按开发者证书签，否则做 adhoc 签名。应用只在菜单栏，Dock 里没有图标。`macos/dist/` 不进 git。发布优化构建用 `DROPAGENT_CONFIGURATION=release bash macos/package-app.sh`。

## 权限与快捷键

只暂存、预览、提取文字：**不需要**任何额外权限。

抓当前网页（⌃⌥W）才会申请：辅助功能（读前台浏览器的地址和标题）、自动化（问 Safari / Chrome / Edge 当前网址）、屏幕录制（给前台窗口拍一张）。拒绝之后仍然可以拖文件、粘贴、提取文字。拖入或粘贴网址也会去抓正文，但登录墙后面的正文不承诺拿得到。

默认快捷键（设置里可改）：

| 快捷键 | 作用 |
| --- | --- |
| ⌃⌥D | 打开 / 关闭面板 |
| ⌃⌥W | 把当前 Safari / Chrome / Edge 页加入架子 |
| ⌃⌥A | 加入前台应用里选中的本地文件 |
| ⌘V | 从剪贴板贴入 |

## 现在不会做的

- 不覆盖原文件，不把结果自动写回原路径。
- 不加载用户全局 MCP、Hooks、项目规则。
- 不解析 TUI 画面，不模拟键盘去点终端菜单。
- 不接云端 API / Ollama，不上 Mac App Store。
- 不为某一家办公套件、聊天软件或 AI 桌面做插件。
- 不把扫描件 PDF 当成已经 OCR 完成。

## 开发

产品事实以 [`01-requirements.md`](01-requirements.md)、[`02-prototype-design.md`](02-prototype-design.md) 为准。怎么改见 [`CONTRIBUTING.md`](CONTRIBUTING.md)，漏洞请走 [`SECURITY.md`](SECURITY.md)。

```bash
cd macos && swift run DropAgentCheck
```

```bash
cd macos && swift build --product DropAgent
```

诊断入口使用新建的空工作区。未提供 `DROPAGENT_ROOT` 时自动创建，目录非空时拒绝运行。预览保存在该根的 `preview/`，工作台截图保存在 `ui/`。每次使用不同目录。

```bash
APP="macos/dist/DropAgent Local.app/Contents/MacOS/DropAgent"
"$APP" --preview
for suite in ui workbench panel wheel; do
  "$APP" --e2e "--$suite-only" || break
done
```

后台回归可运行以下命令。它们不会把工作台或终端窗口带到前台。稳定性检查会启动并中断自己的专用测试实例，验证重启恢复、窗口获焦和重复导出。轮盘在后台使用私有拖放板，测试落点、路由、取消和文件，不会把轮盘放到桌面。屏幕实际显示、菜单栏和外部拖出仍需单独实操。内核的网页验证使用回环服务器，测试正文和截图不依赖外网。

```bash
"$APP" --preview --background
"$APP" --e2e --background --ui-only
"$APP" --e2e --background --workbench-only
"$APP" --e2e --background --wheel-only
"$APP" --e2e --background --stability-only
```

在后台工作台检查命令末尾追加 `--idle-sample`，可用私有板连续更新 120 次，再观察 20 秒内的进程 CPU 时间。短测只覆盖工作台、剪贴板监听和文件预览，不能推算正常桌面的整日耗电。

抓取和完整端到端诊断需要独立的 Chrome for Testing 或 Chromium 应用包。将 `TEST_BROWSER` 设为其 `.app` 路径。脚本用回环地址提供合成网页，退出时关闭本次浏览器并移除临时资料目录。完整模式还需要本机 Grok 命令，动作由测试替身驱动。

```bash
python3 macos/scripts/test-browser.py "$APP" "$TEST_BROWSER"
python3 macos/scripts/test-browser.py "$APP" "$TEST_BROWSER" --full
```

真实模型验收须单独运行。以下测试会用 CLI 的现有登录向对应模型提交合成材料，可能消耗额度。终端验证使用两轮写出的文件核对上下文，不读取终端画面。

```bash
"$APP" --e2e --background --live-runtime codex --actions probe
"$APP" --e2e --background --live-runtime codex --actions summarize,extract,points,todos,quotes,translate,redact,toMarkdown,brief,shortcut
"$APP" --e2e --background --live-runtime codex --actions pdf,ocr,clipboard
# 以下终端会话会显示窗口。
"$APP" --e2e --live-runtime codex --actions terminal
python3 macos/scripts/test-browser.py "$APP" --live-markdown codex
```

## 许可

[MIT](LICENSE)。终端内嵌用了 [SwiftTerm](NOTICE)（MIT）。
