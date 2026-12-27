---
name: molis-drop
description: A calm native menu-bar shelf with warm surfaces, mist-blue accents, and restrained icon color.
colors:
  panel: "#fdfdfc"
  sidebar: "#fdfdfc"
  action: "#1b1c1f"
  dark-action: "#f2f3f6"
  field: "#f2f2f1"
  dark-field: "#25262a"
  warning: "#885716"
  dark-warning: "#ebbb75"
  hover: "#eeeeee"
  selection: "#ededec"
  text: "#1b1c20"
  muted: "#5f636e"
  accent: "#536590"
  dark-panel: "#19191c"
  dark-sidebar: "#19191c"
  dark-accent: "#a6afd5"
  dark-text: "#f0f0f3"
  dark-muted: "#a6a7b1"
  line: "#e8e8e6"
  dark-line: "#2b2b2f"
---

# 当前视觉约定

[交互原型](prototype/index.html) 与[工作台需求](specs/molis-drop/spec.md) 对齐 Molis Work 的 Pure Studio 外观。AppKit 与 SwiftUI 共享 Palette 的颜色。保留原生的菜单、焦点、预览和拖放反馈。

- 投放三角与托盘组成产品标志。产品名固定写作 molis-drop。顶栏 48 pt，仅展示一次文件标题，目录可收起。文件名、类型与工作副本状态归内容区。
- 默认窗口 1160 × 640 pt，最小 800 × 480 pt，宽度含投影留白。外框 17 pt 圆角。目录 213 pt，行高 33 pt。预览与目录同底，正文两侧留白 42 pt，对照时收至 22 pt。
- 主操作使用墨色与反白文字，深色模式反转。雾蓝用于焦点。选中行有实点和更醒目的文字，颜色集中在文件图标和状态。危险操作有明确动词和后果。图标与正文均支持浅深色。
- 使用 SF Pro 与苹方。文档一级标题 25 pt，二级标题 17 pt，正文 14 pt。目录文字 13 pt，辅助信息主要使用 12 pt。键盘焦点清晰，减少动态效果时关闭非必要位移。
- 拖入时覆盖原提示。正常阅读、确认、运行、对话和交付各自只出现相关控件。目录里的更多操作可聚焦，隐藏保留文件，永久删除须确认。
- 确认前可查看全文，窄窗口按剩余空间重新分配预览。对照在窄窗口上下排列。生成结果底栏固定对照与取走入口。
- 轮盘沿用六个落点和中心取消区。剪贴板未授权时不自动记录，启用后先显示最近三条。点记录只预览，加入材料与复制分别操作。
