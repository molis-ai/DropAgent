# molis-drop

当前品牌与界面见 `specs/molis-drop/spec.md`。产品事实以 `01-requirements.md`、`02-prototype-design.md` 为准。分包、调用链、禁区以 `03-tech-architecture.md` 和 `design/modules/` 为准。不要在 Adeptify 仓库里改这个产品。

## 栈

- macOS 14+，Swift 6，AppKit + SwiftUI
- 内核：`macos/Packages/`（无 UI，可单测）
- 壳：`macos/App`（菜单栏、面板、快捷键、PTY）
- 设计原型：`prototype/index.html`（禁止在原型发明内核没有的业务规则）

## 命令

```bash
cd macos && swift run MolisDropCheck
cd macos && swift build --product molis-drop
bash macos/package-app.sh   # 装进 dist/molis-drop.app；有 Developer ID 就签，否则 adhoc
MOLIS_DROP_ROOT=/tmp/molis-drop-preview-root macos/.build/debug/molis-drop --preview
MOLIS_DROP_ROOT=/tmp/molis-drop-e2e-live macos/dist/molis-drop.app/Contents/MacOS/molis-drop --e2e
# Safari、Chrome 或 Edge 在最前时：
MOLIS_DROP_ROOT=/tmp/molis-drop-capture-live macos/dist/molis-drop.app/Contents/MacOS/molis-drop --capture
```

## 禁区

- 禁止 Utils / Common / Helper 杂烩包；跨模块只走 public API；App 是唯一装配点
- 不加载用户全局 MCP / Hooks；Prompt 里不写原件路径
- 不自动覆盖用户原文件；复制不用符号链接
- 第一版不上 Mac App Store。BYOK 仅按 specs/prologue-byok/spec.md 经 Prologue 连接用户明确选择的模型。不接 Ollama 专用接口
- 不解析 TUI 画面、不模拟键盘去点终端菜单
