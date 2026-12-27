import Foundation

enum SettingsGuideCopy {
    static var dropInTitle: String { Copy.t("添加材料", "Add files") }
    static var dropIn: String {
        Copy.t(
            "拖到打开的面板任意处、菜单栏图标或轮盘的「加入材料」，即可添加副本。轮盘还可选择总结、提取信息、翻译和转为 Markdown。轮盘只准备材料，检查接收方和范围后再发送。",
            "Drop onto the open panel, the menu bar icon, or the wheel’s Add files option to add a copy. The wheel also offers summaries, data extraction, translation, and Markdown conversion. The wheel prepares materials for review before sending."
        )
    }

    static var filesTitle: String { Copy.t("从其他应用添加", "Add from another app") }
    static func files(observing: Bool, stageFiles: Bool = false) -> String {
        let selection = Copy.t(
            "「加入选中的文件」支持 Finder 和桌面多选。在编辑器中，尝试读取选中或当前打开的本地文件。",
            "Add selected files works with multiple items in Finder and on the desktop. In editors, it looks for selected files or the open local document."
        )
        let history = observing
            ? Copy.t("剪贴板历史已开启。", "Clipboard history is enabled.")
            : Copy.t("剪贴板历史已暂停。", "Clipboard monitoring is paused for history.")
        let status = stageFiles
            ? Copy.t("在其他应用复制本地文件会直接加入材料，原件留在原处。", "Copying local files also adds them as materials. molis-drop keeps the originals in place.")
            : Copy.t("未开启自动暂存复制的文件，仍可手动粘贴。剪贴板历史可独立开关。", "Automatic file staging is off. You can still paste manually. Clipboard history has a separate switch.")
        return [selection, history, status].joined(separator: Copy.t("", " "))
    }

    static var acceptsTitle: String { Copy.t("支持的内容", "Supported content") }
    static func accepts(pasteKey: String) -> String {
        Copy.t(
            "支持文件夹、PDF、图片、文本、Markdown 和链接。按 \(pasteKey) 粘贴当前剪贴板。点选历史记录只预览，点「加入材料」才会复制到材料区。",
            "Add folders, PDFs, images, text, Markdown and links. Press \(pasteKey) to paste the current clipboard. Click a history item to preview it, then choose Add to materials to work on a copy."
        )
    }

    static var browserTitle: String { Copy.t("抓取网页", "Capture a page") }
    static var browser: String {
        Copy.t(
            "拖入或粘贴网址，会按地址获取正文和页面截图；需要登录的页面可能只保留链接。要抓取当前窗口，请将 Safari、Chrome 或 Edge 置于最前，再使用「抓取当前页」。浏览器标签无法拖入时，可复制网址。发送到「对话」只传递链接。",
            "Drop or paste a URL to fetch its text and a page snapshot. Pages requiring sign-in may retain only the link. To capture the current window, bring Safari, Chrome, or Edge to the front and use Capture Current Page. If a tab cannot be dropped, copy its URL. Sending to Chat passes only the link."
        )
    }

    static var readsTitle: String { Copy.t("读取范围", "What gets read") }
    static var reads: String {
        Copy.t(
            "网页抓取读取前台浏览器的地址、标题、正文和窗口截图，按需申请辅助功能与自动化权限。动作使用任务副本，提示词不含原件路径，也不加载全局 MCP 或 Hooks。PDF 与图片文字提取在本机完成。",
            "Page capture reads the front browser’s URL, title, text, and window snapshot, requesting Accessibility and Automation access as needed. Actions use job copies; prompts exclude original paths, and global MCP or Hooks are not loaded. PDF and image text extraction runs on your Mac."
        )
    }

    static var writesTitle: String { Copy.t("存储与权限", "Storage and permissions") }
    static var writes: String {
        Copy.t(
            "材料副本保存在「写入区域」，生成的文件保存在「输出结果」，可在设置中更改位置。快捷动作不覆盖原文件。选择自己的模型时，确认过的材料发给该服务商。对话可另存为结果。选择外部 CLI 时，终端使用自身权限，不受副本沙箱限制，请核对授权提示。",
            "Copies are saved in Incoming files and generated files in Results. Change these locations in Settings. Actions do not overwrite originals. With your own model, confirmed materials go to that provider. You can save replies as files. An external CLI uses its own permissions and is not restricted to the copy sandbox. Review permission prompts."
        )
    }

    static var dropOutTitle: String { Copy.t("导出结果", "Export results") }
    static var dropOut: String {
        Copy.t(
            "可复制文件、拖到接收应用，或多选结果后点「导出到…」。重名文件会自动编号。导出后，molis-drop 中的副本会保留。隐藏只移出列表，删除结果会清理该任务的文件夹。拖出网页材料时，文件夹里包含链接和已获取的正文、截图。",
            "Copy a file, drag it to another app, or select results and choose “Export to…”. Duplicate names are numbered. After export, copies remain in molis-drop. Hiding only removes the entry from the list. Deleting a result removes its job folder. A dragged web page includes its link and any text and screenshot captured."
        )
    }
}
