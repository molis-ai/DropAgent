# 参与 molis-drop

产品事实以 `01-requirements.md`、`02-prototype-design.md` 为准。模块边界见 `03-tech-architecture.md` 和 `design/modules/`。

## 环境

- macOS 14+
- Swift 6（Xcode 或 Command Line Tools）

## 检查

在 `macos/` 下：

```bash
swift run MolisDropCheck
swift build --product molis-drop
```

默认检查只使用离线测试替身和合成材料，不登录 CLI。完整 BYOK 应用依赖配套 SDK，见 [README](README.md#从源码构建)。真实模型、浏览器和终端验收需单独授权和记录。

图形端到端（需要本机 GUI）：

```bash
MOLIS_DROP_ROOT=/tmp/molis-drop-e2e-live macos/.build/debug/molis-drop --e2e
```

## 改行为

会改变界面、Recipe 或数据规则时，先写或更新 `specs/<task>/spec.md`，再改代码。不要在 `prototype/index.html` 里发明内核没有的规则。

不要：覆盖用户原件、接云端 API、解析 TUI 画面、加载用户全局 MCP / Hooks。
