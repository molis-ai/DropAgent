# 模块：Job

包：`MolisDropJob`。编排在 `JobService`，副本目录磁盘操作在 `JobWorkspace`。

## 做什么

对选中条目做**副本任务**：建 `Jobs/<id>`、按 Recipe 调 Agent、把完整结果收到 `output/`、记 `events.jsonl`、跑完校验原件 Hash、把输入 `patch` 回 idle、`Shelf.addResult` 追加产出。人还停在这次材料上时，App 选中该结果并打开内容台。

BYOK 经 App 注入 `ModelExecution`。Job 只读取当次已确认的 `input/` 副本，用 `inputs.json` 保留各部分原名和实际落盘名。模型只返回正文，Job 负责校验及写入输出文件。加密回执与请求、来源及输出名相符时，可调用 `restoreDelivery` 本机补交付。对照读取 `inputSnapshots`，无法核对时不回退到当前材料。

## 不做什么

不画 UI。不投递 TUI。不改用户原路径上的文件。不加载用户全局 MCP（通过 Agent 的隔离配置）。

## Public

```text
start(itemIDs: [ItemID], recipe: RecipeID, optionID: String? = nil, custom: CustomJobSpec? = nil, expectedRuntime: AgentPresence? = nil, model: ModelExecution? = nil) async throws -> JobID
cancel()                 // 第一版同时只跑一个
job(id:) -> JobRecord?   // 读 manifest.json；没有则 nil
deleteOwnedOutput(_ record: ResultRecord)  // 删 Jobs 下该任务目录；路径必须在 Jobs 根之内，不删整个 Jobs
```

开始前：条目必须是 idle（或 failed 可重试）。`confirm` 由 App 处理，点确认才 `start`。

隐藏只移除列表项。显式删除通过任务目录、UUID、清单中的输入标识和产物名核验归属，产物已经被移走时也清理剩余任务副本。复制之前先写入任务清单。准备失败立即回收本次新建且尚未提交执行器的目录。执行开始后发生错误时，仍保留诊断和有效的部分交付，未生成文件时由记录的 `jobDirectory` 指向本次任务，供重启后主动删除。无法证明归属时不删磁盘文件。`retainedDirectory(for:)` 复用同一套归属校验。强制中断后，用户可显式检查半成品，App 不自动打开或认定为完整交付。

## 目录

```text
Application Support/molis-drop/Jobs/<id>/
  input/    从 Item.parts / Inbox 复制，只读
  work/     Agent cwd
  output/   唯一允许回到架子的新文件
  manifest.json
  events.jsonl
```

复制，不用 symlink。Prompt 只含 `work/` 相对路径，并要求把完整结果写成约定文件名；文件里必须是交付正文，不要只口头回复，也不要写「已写入某某文件」。

Agent 退出后，`RecipeOutput.collect` 先检查 `work/` 里按约定名称写出的文件，再看 `output/` 中的文件，最后看命令返回的正文。不能按时间猜测或拿其他新文件兜底。拒绝符号链接、硬链接、空文档、进度、运行时事件和仅描述完成的回执。抽取结果应是非空 JSON 对象，指定要点、待办或引用时还要核对字段。失败后仍可取回通过同一校验的交付。输入与输出重名时，正常收取和失败取回均使用复制后实际分配的输入名。侧栏对重名编号，磁盘保留各任务约定的产出名。

任务副本里的项目指令和配置采用普通文件名，目录中的同类文件也按此处理。文件清单逐项引用相对名称。架子副本和原件保留原名称。原生文字提取直接写 `ocr.md` 或 `pdf.md`，不走 Agent 回执解析。

## Recipe（六个 AI 动作、自定义动作和本机文字提取）

每个 Recipe 声明：要哪些 kind、最少几份（「整合」为 2，其余 1）、产出文件名、是否需要网络、是否需要 Agent。AI 动作按用户明确选择的模型或 CLI 执行。`imageText` 只接受图片，`requiresAgent = false`，用本机 Vision 写 `ocr.md`。`pdfText` 只接受 PDF，同样不需要 Agent，按页优先读文字层，扫描页用本机 Vision 识别，保留页序后写 `pdf.md`。

抽取动作的四个选项统一交付 JSON 对象。要点为非空字符串数组，待办每项具备任务、负责人、截止时间，缺失字段用 null。引用和数据用数组并保留来源。合法的空待办或空引用可以保留。只有进度、状态或完成口播的对象不交付，业务记录中含有 status 字段不影响其他信息。

禁止开放「任意 shell 一行」。新 Recipe = 新声明，不是用户贴脚本。

## Hash

入架时用稳定副本生成校验值。若材料记录了原件校验值，任务完成时重新读取外部路径核对。发生变化、原件缺失或读取失败会标记失败，同时保留输出并说明结果依据副本。重新作为材料的结果、仅在拖放时可读的临时文件没有长期可核对的外部原件。

## 调用

使用外部终端时，`Agent.run` 检查用户已选择的 `recipePresence` 和实际非交互入口。使用 BYOK 时只向 `ModelExecution` 提交确认的数据。`imageText` / `pdfText` 在本机处理图片、PDF 文字层和扫描页。交付后输入恢复 idle 并登记结果。取消不写结果。需要 AI 且未选择可执行目标时保留材料，提供设置入口。
