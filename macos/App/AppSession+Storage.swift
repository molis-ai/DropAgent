import AppKit
import DropAgentIngest
import Foundation

enum SaveIssue: Int, Hashable {
    case draft, shelf, clipboard, preferences, runtime, onboarding

    @MainActor var name: String {
        switch self {
        case .draft: Copy.t("编辑的副本", "Edited copy")
        case .shelf: Copy.t("材料和结果", "Materials and results")
        case .clipboard: Copy.t("剪贴板历史", "Clipboard history")
        case .preferences: Copy.t("偏好设置", "Preferences")
        case .runtime: Copy.t("终端设置", "Runtime settings")
        case .onboarding: Copy.t("引导状态", "Onboarding")
        }
    }
}

extension AppSession {
    func protectUnreadable(_ file: URL) {
        if FileManager.default.fileExists(atPath: file.path) {
            protectedFiles.insert(file)
            errorText = Copy.t("无法读取设置。请恢复目录权限后重新打开。", "Could not read settings. Restore access and reopen the app.")
        } else {
            errorText = Copy.t("设置文件损坏，原文件已备份。暂时使用默认设置。", "The settings file was damaged. A backup was kept and defaults are active.")
        }
    }

    func setSaveIssue(_ issue: SaveIssue, _ failed: Bool) {
        guard saveIssues.contains(issue) != failed else { return }
        if failed { saveIssues.insert(issue) } else { saveIssues.remove(issue) }
    }

    var saveWarning: String {
        let names = saveIssues.sorted { $0.rawValue < $1.rawValue }.map(\.name)
        return Copy.t("\(names.joined(separator: "、"))尚未保存。请检查文件夹权限和可用空间。",
                      "Unsaved changes to \(names.joined(separator: ", ")). Check folder access and free space.")
    }

    func savePreferences() {
        setSaveIssue(.preferences, protectedFiles.contains(DropAgentPaths.prefsFile) || !prefs.save())
    }

    func saveRuntimePreferences() {
        let file = DropAgentPaths.settingsFile
        setSaveIssue(.runtime, protectedFiles.contains(file) || !DropAgentPaths.save(settings, to: file))
    }

    func saveOnboarding() {
        do {
            try Data("1".utf8).write(to: DropAgentPaths.onboardedFile, options: .atomic)
            setSaveIssue(.onboarding, false)
        } catch { setSaveIssue(.onboarding, true) }
    }

    func rescueDrafts() {
        guard saveIssues.contains(.draft) else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = Copy.t("另存草稿", "Save drafts")
        panel.message = Copy.t("把未保存的编辑放入新的子文件夹。原来的副本不会更新。", "Save unsaved edits into a new subfolder. Existing copies will stay unchanged.")
        guard let folder = OpenPanelHost.run(panel).first else { return }
        do {
            if let saved = try StageEdit.rescueDrafts(in: folder) {
                stopStageEdit()
                errorText = Copy.t("草稿已另存到「\(saved.lastPathComponent)」。需要继续编辑时可作为新材料加入。",
                                   "Drafts saved in “\(saved.lastPathComponent)”. Add them as new materials to continue.")
            }
            setSaveIssue(.draft, false)
        } catch {
            errorText = Copy.t("草稿另存失败，内容仍然保留。请换个文件夹再试。", "Could not save the drafts. They are still in memory. Try another folder.")
        }
    }

    func retrySaving() {
        flushStageEdit()
        if saveIssues.contains(.preferences) { savePreferences() }
        if saveIssues.contains(.runtime) { saveRuntimePreferences() }
        if saveIssues.contains(.onboarding) { saveOnboarding() }
        if shelf.hasUnsavedChanges { shelf.retrySave() }
        if clipHistory.hasUnsavedChanges { clipHistory.retrySave() }
        refresh()
        refreshClips()
    }
}
