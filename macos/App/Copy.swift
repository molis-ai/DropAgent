import MolisDropJob
import MolisDropShelf
import Foundation

enum Copy {
    nonisolated(unsafe) static var language: AppLanguage = .system

    static func t(_ zh: String, _ en: String) -> String {
        language.resolved == .en ? en : zh
    }

    static var htmlExtractedHint: String {
        t("已提取 HTML 正文；原网页布局未保留。", "Text extracted from HTML. The original page layout is not preserved.")
    }

    static var unavailableResults: String {
        t("所选结果中有未生成文件的项目，请单独选择可用的文件。", "Some results have no files. Select only available results.")
    }

    static var stageEditHint: String {
        t("正在编辑副本。原文件保持不变。", "Editing a copy. The original stays unchanged.")
    }

    static var stageReadHint: String {
        t("点击编辑副本", "Click to edit the copy")
    }

    static func kindWord(_ kind: ItemKind) -> String {
        switch kind {
        case .pdf: return t("文档", "Document")
        case .image: return t("图片", "Image")
        case .url: return t("链接", "Link")
        case .markdown: return t("文稿", "Note")
        case .clip: return t("剪贴板", "Clipboard")
        case .web: return t("网站", "Page")
        case .folder: return t("文件夹", "Folder")
        case .file: return t("文件", "File")
        }
    }

    static func choice(_ choice: RecipeChoice) -> String {
        t(choice.title, choiceTitles[choice.id] ?? choice.title)
    }

    private static let choiceTitles = [
        "short": "Short · 200 chars", "medium": "Medium · 500", "long": "Long · 1000", "outline": "Outline",
        "points": "Key points", "todos": "Tasks", "quotes": "Quotes & data", "json": "Full JSON",
        "zh-en": "Chinese & English", "zh": "Chinese", "ja": "Japanese", "ko": "Korean",
        "contact": "Contact details", "ids": "Amounts & IDs", "all": "All",
        "structure": "Keep structure", "body": "Body only", "toc": "With contents",
        "page": "One page", "full": "Full document"
    ]

    // The kernel persists stable status labels. Translate them when viewed so
    // a language change applies to past results too, without rewriting content.
    static func jobMessage(_ original: String) -> String {
        guard language.resolved == .en else { return original }
        if let message = jobLabels[original] { return message }
        if original.hasPrefix("识别 ") { return "Recognizing " + original.dropFirst(3) }
        if original.hasPrefix("抽出 ") { return "Extracting " + original.dropFirst(3) }
        if original.hasPrefix("任务失败（退出码 ") {
            let status = original.dropFirst("任务失败（退出码 ".count).prefix { $0.isNumber || $0 == "-" }
            return "The command exited with code \(status). Check sign-in, version and permissions."
        }
        return original
    }

    private static let jobLabels = [
        "篇幅": "Length", "抽取": "Extract", "语言": "Language", "译成": "Translate to",
        "范围": "Scope", "版式": "Layout", "源语言自动识别": "Source language detected automatically",
        "本机识别，不发送": "Recognized on this Mac", "复制到 input/ 与 work/": "Preparing working copies",
        "开始运行": "Starting", "收尾": "Finishing", "在写结果": "Writing result",
        "在写文件": "Writing file", "工具调用": "Using a tool", "工具调用完成": "Tool finished",
        "联网": "Accessing the network", "思考中": "Thinking", "进行中": "In progress",
        "处理被取消，可以重新运行。": "Canceled. You can run this again.",
        "失败": "Failed", "等待授权": "Waiting for approval", "写入 output/": "Saving the result",
        "正在收取结果": "Collecting the result", "正在读取材料": "Reading materials",
        "正在查找任务材料": "Locating materials", "正在整理交付文件": "Preparing the result",
        "正在处理材料": "Processing materials", "任务失败": "The task failed.",
        "上次处理已中断，请重新选择动作。": "Processing was interrupted. Choose an action to try again.",
        "原件中途变了，结果按副本做的": "The original changed. This result uses the staged copy.",
        "这次没有生成文件": "No usable file was produced.",
        "抽取结果不是有效的 JSON 对象，请重试。": "Invalid JSON. Try the extraction again.",
        "抽取结果缺少所选字段或 JSON 格式有误，请重试。": "The JSON is invalid or missing the requested fields. Try again.",
        "未找到所选终端工具": "The selected CLI was not found.",
        "终端长时间没有响应，请检查登录状态后重试。": "The runtime timed out. Check sign-in and retry.",
        "终端输出过大，请缩小材料范围后重试。": "The response was too large. Try fewer materials.",
        "执行器已变化，请重新确认。": "The runtime changed. Review the action again.",
        "材料副本已缺失，请重新添加。": "A copy is missing. Add the material again.",
        "磁盘空间不足，清理空间后请重试。": "Free up disk space and try again.",
        "无法写入任务目录，请检查工作区权限。": "Check write access to the job folder.",
        "打不开这张图": "This image cannot be opened.", "打不开这份 PDF": "This PDF cannot be opened.",
        "这份 PDF 有密码，抽不出文字": "This PDF is password-protected. Use an unlocked copy.",
        "任务失败，当前执行环境未通过登录验证。请检查登录状态或切换终端工具。": "Sign-in failed in the current runtime. Check your login or choose another CLI.",
        "任务失败，请先在本机终端登录该工具后重试": "Sign in to this CLI in Terminal, then try again.",
        "任务失败，服务额度不足或请求过于频繁，请稍后重试": "Usage or rate limit reached. Try again later.",
        "任务失败，命令参数不兼容，请检查终端工具版本": "Unsupported command options. Check the CLI version.",
        "任务失败，操作需要授权，可改用终端处理": "The CLI needs approval. Try a terminal session.",
        "任务失败，请检查网络连接后重试": "Check your connection and try again.",
        "已请求 Workspace Sandbox，实际限制由执行器提供": "Workspace sandbox requested",
        "未确认工作区限制，仍在副本目录跑": "Working on copies. Workspace limits are unconfirmed.",
        "在终端执行，不是副本沙箱": "Real terminal session, with ordinary terminal permissions"
    ]

    static func recipeSettings(_ id: RecipeID) -> String {
        switch id {
        case .imageText: return t("图片文字提取", "Image text")
        case .pdfText: return t("PDF 文字提取", "PDF text")
        default: return recipeShort(id)
        }
    }

    static func recipeShort(_ id: RecipeID) -> String {
        switch id {
        case .summarize: return t("总结", "Summarize")
        case .extract: return t("提取信息", "Extract data")
        case .imageText: return t("提取文字", "Extract text")
        case .pdfText: return t("提取文字", "Extract text")
        case .translate: return t("翻译", "Translate")
        case .redact: return t("脱敏", "Redact")
        case .toMarkdown: return t("转为 Markdown", "To Markdown")
        case .brief: return t("整合", "Combine")
        case .shortcut: return t("自定义动作", "Custom action")
        }
    }

    static func recipeFull(_ id: RecipeID) -> String {
        switch id {
        case .summarize: return t("总结文件", "Summarize the file")
        case .extract: return t("提取结构化信息", "Extract structured data")
        case .imageText: return t("提取图片文字", "Extract image text")
        case .pdfText: return t("提取 PDF 文字", "Extract PDF text")
        case .translate: return t("翻译文件", "Translate the file")
        case .redact: return t("敏感信息脱敏", "Redact sensitive information")
        case .toMarkdown: return t("转换为 Markdown", "Convert to Markdown")
        case .brief: return t("整合多份材料", "Combine files")
        case .shortcut: return t("快捷动作", "Shortcut action")
        }
    }

    static func recipeBlurb(_ id: RecipeID) -> String {
        switch id {
        case .summarize: return t("提炼重点，生成摘要", "Turn key points into a summary.")
        case .extract: return t("提取要点、待办或结构化数据", "Extract key points, tasks, or structured data.")
        case .imageText: return t("在本机识别图片中的文字", "Recognize text on your Mac.")
        case .pdfText: return t("在本机提取 PDF 中可选择的文字", "Extract selectable PDF text on your Mac.")
        case .translate: return t("译为指定语言，尽量保留格式", "Translate while preserving formatting where possible.")
        case .redact: return t("移除联系方式、证件等敏感信息", "Remove contact details, IDs, and other sensitive data.")
        case .toMarkdown: return t("生成可编辑的 Markdown 文件", "Create an editable Markdown file.")
        case .brief: return t("将多份材料整理为一份文档", "Combine several files into one document.")
        case .shortcut: return t("在副本上执行自定义指令", "Run a custom instruction on a copy.")
        }
    }

    static var otherShort: String { t("对话", "Chat") }

    static var otherBlurb: String {
        t("将指令和选中材料发送给所选终端", "Send instructions and selected files to the selected terminal.")
    }

    static func recipeStored(_ stored: String?) -> String {
        guard let stored, stored.isEmpty == false else { return t("动作", "Action") }
        if let id = RecipeID.fromStored(stored) { return recipeFull(id) }
        return stored
    }

    static func displayPath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = url.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}
