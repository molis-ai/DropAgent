# molis-drop 原生工作台验收

2026-12-27 · macOS arm64 · 基线 d6e5184 · [需求](spec.md) · [交互原型](../../prototype/index.html)

## 已验证

Review 和 Release 各运行一次模型、工作台、界面、轮盘、稳定性五组后台检查，全部通过。另用 Review 运行预览、保存故障注入、前台完整流程和单独网页抓取。

| 路径 | 实际操作与结果 |
|---|---|
| 仓库与升级 | 公开仓库沿用 ID 1358764288，改名为 molis-ai/molis-drop 后核对 origin 和 HEAD。用临时目录分别构造默认、Local、Review 的空环境、旧目录与新旧共存环境。新环境使用新名称，旧目录原位打开，两者都在时优先使用新目录。旧文件字节未改变。|
| 原型与构建 | 原型脚本语法检查通过。独立 Molis 测试浏览器检查产品名、总结、查看原文、返回和六个落点。Swift 内核 MolisDropCheck 通过。构建 Review 和 Release 两个应用包，均通过本地临时签名校验。核对 Release 的显示名、包名和可执行文件名均为 molis-drop。|
| 引导与结果 | 从示例 PDF 提取，检查正文、原件字节和冻结输入。结果只引导取走。重复导出不覆盖文件，作为材料重新导入的副本独立保留。对照在宽窗左右、窄窗上下排列。|
| 目录与删除 | 检查收起目录后选择保留、材料及结果多选、剪贴板只读预览、丢失文件和筛选。验证三个原生菜单的实际项目与可用性，从菜单执行复制并核对对象。取消删除后记录仍在，确认后仅删除相应内容。|
| [AI 设置](add-model.png) | 从「使用自己的模型」进入编辑，核对编辑时暂停剪贴板记录、关闭后恢复。检查常规和紧凑窗口。协议或完整地址变化后必须重新输入密钥。小窗口设置页需要向下滚动。|
| 对话 | 在实际挂载的 AppKit 输入框上检查辅助名称和多行高度。使用带未提交拼音的 NSTextView 测试命令处理，候选期间不发送，换行不发送，回车进入核对。|
| [回答保存失败](answer-not-saved.png) | Review 包使用真实 Prologue SDK、WebKit 和合成网络响应。问题已写入后让对话目录不可写。回答仍可读，问题未填回，重发与切换受限。恢复目录后仅重试保存，重新解密打开只有一问一答，传输层调用总数为 1。故障注入仅在 Debug 中编译。|
| 模型与终端 | WebKit 存活探针到第 300 秒，三种协议、断帧拒绝、取消、图片授权和过期、OCR、会话重开与计量检查通过。终端使用测试进程，覆盖收起与设置切换保持实例、失败重试和退出清理。|
| 轮盘与稳定性 | 验证连续投放、临时空拖放板、重叠面板命中、直接投放、取消和持久化副本。中断任务重启后不会重复执行。覆盖草稿恢复、权限轮询、窗口焦点与重复导出。|
| 前台网页与交付 | 使用 Chrome for Testing、独立资料目录、私有测试剪贴板和回环地址。完整前台 E2E 通过。单独抓取合成网页，检查正文中的 7319、原始网址和 PNG 文件。|
| 视觉 | 在原生诊断窗口核对浅深主题、中英文、1160 × 640、800 × 640 和 800 × 480 pt 代表场景。确认按钮及返回按钮可见，英文动作不再截断露出半个按钮。浅色辅助字在底色、悬停、选中上的对比度分别为 5.90、5.18、5.13，深色分别为 7.34、6.47、5.91。比值按调色板 sRGB 计算。|

[浅色工作台](../../docs/readme/workbench-light.png) · [深色工作台](../../docs/readme/workbench-dark.png) · [发送确认](../../docs/readme/workbench-confirm.png) · [最小窗口对话](../../docs/readme/workbench-chat.png) · [结果](../../docs/readme/workbench-result.png) · [剪贴板](../../docs/readme/workbench-clipboard.png)

## 复现

按 [README](../../README.md) 准备锁定的 SDK 与 esbuild。在仓库根目录运行以下命令。诊断模式自动分配空工作区，显式指定目录时每次使用不同的空目录。前台检查需要独立的 Chrome for Testing 或 Chromium 应用包。

```bash
(cd macos && swift run MolisDropCheck)
(cd macos && bash scripts/build-prologue.sh --probe && node --test Prologue/runtime.test.mjs)
MOLIS_DROP_VARIANT=review bash macos/package-app.sh
MOLIS_DROP_CONFIGURATION=release bash macos/package-app.sh
plutil -lint macos/dist/molis-drop.app/Contents/Info.plist
for bundle in 'macos/dist/molis-drop Review.app' macos/dist/molis-drop.app; do
  codesign --verify --deep --strict --verbose=2 "$bundle" || exit 1
  for suite in model workbench ui wheel stability; do
    "$bundle/Contents/MacOS/molis-drop" --e2e --background "--$suite-only" || exit 1
  done
done
app="macos/dist/molis-drop Review.app/Contents/MacOS/molis-drop"
"$app" --preview --background
python3 macos/scripts/test-browser.py "$app" "$TEST_BROWSER" --full
python3 macos/scripts/test-browser.py "$app" "$TEST_BROWSER"
```

## 验收边界

前台截图优先使用 ScreenCaptureKit。构建时旧回退分支的 `CGWindowListCreateImage` 有 macOS 14 弃用警告。内核与前台检查中出现 CoreGraphics PDF 日志，未给出具体文件或原因。PDF 提取、原件校验和导出断言均通过。

诊断中的模型内容和外部 CLI 使用测试数据。没有使用个人密钥、付费请求或个人剪贴板。保留旧系统应用标识和钥匙串命名空间，未在日常 Home 上实际覆盖升级。离屏截图可能不包含 PDFKit 的分块图层，因此单独验证了挂载的 PDFView、文档路径、页面图像和提取结果。未代替本人确认真实输入法、VoiceOver 朗读、第三方应用拖出和日常使用。远端 CI、开发者签名、公证、对外发布和本人验收单独记录。
