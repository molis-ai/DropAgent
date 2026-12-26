import SwiftUI
import DropAgentAgent

struct ModelSettings: View {
    @ObservedObject var session: AppSession
    @State private var draft = ModelConnection()
    @State private var secret = ""
    @State private var editing = false
    @State private var deleting: ModelConnection?
    @State private var testing: ModelConnection?
    @State private var note: String?

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                SettingsForm.sectionTitle("Molis Prologue · BYOK")
                Spacer()
                Button(Copy.t("添加模型", "Add model")) {
                    draft = ModelConnection()
                    begin()
                }.disabled(busy)
            }
            Text(Copy.t("无需安装 CLI。请求直接发送到所选服务，费用由服务商结算。", "No CLI needed. Your chosen provider receives the request and bills your account."))
                .font(.caption).foregroundStyle(Palette.muted)
            if editing { editor }
            ForEach(session.models) { model in
                VStack(alignment:.leading,spacing:6) {
                    Text(model.name.isEmpty ? model.model : model.name + " · " + model.model).font(.headline).lineLimit(2)
                    Text(model.endpoint).font(.caption.monospaced()).lineLimit(2).textSelection(.enabled)
                    HStack {
                        if session.checkingModel == model.id {
                            ProgressView().controlSize(.small)
                            Button(Copy.t("停止", "Stop")) { session.modelTask?.cancel() }
                        } else {
                            Button(session.currentModel?.id == model.id ? Copy.t("当前模型","Current") : Copy.t("使用","Use")) {
                                session.chooseModel(model)
                            }.disabled(busy || session.currentModel?.id == model.id)
                            Button(Copy.t("测试连接","Test")) { testing = model }.disabled(busy)
                            Button(Copy.t("编辑","Edit")) { draft = model; begin() }.disabled(busy)
                            Button(Copy.t("删除","Remove"), role:.destructive) { deleting = model }.disabled(busy)
                            if model.checked != nil { Image(systemName:"checkmark.circle").accessibilityLabel(Copy.t("上次连接成功","Last test succeeded")) }
                        }
                    }
                }.padding(10).frame(maxWidth:.infinity,alignment:.leading).background(Palette.panel2,in:RoundedRectangle(cornerRadius:9))
            }
            if let message = note ?? session.modelNote { Text(message).font(.caption).textSelection(.enabled) }
        }
        .onDisappear { end() }
        .alert(Copy.t("测试连接可能消耗额度", "Testing may use credits"), isPresented:presented($testing), presenting:testing) { model in
            Button(Copy.t("测试", "Test")) { note = nil; session.checkModel(model) }
            Button(Copy.t("取消", "Cancel"),role:.cancel) {}
        } message: { model in
            Text(Copy.t("向 \(model.host) 发送合成请求，不包含你的材料。", "Send a synthetic request to \(model.host) without your files."))
        }
        .alert(Copy.t("删除连接和本机密钥？", "Remove this connection and local key?"), isPresented:presented($deleting), presenting:deleting) { model in
            Button(Copy.t("删除","Remove"), role:.destructive) {
                Task { do { try await session.removeModel(model) } catch { note = error.localizedDescription } }
            }
            Button(Copy.t("取消", "Cancel"), role:.cancel) {}
        } message: { model in
            Text(model.displayName + " · " + Copy.t("保留结果和对话。服务商的密钥仍需自行撤销。","Files and chats remain. Revoke the key separately with your provider."))
        }
    }

    private var busy: Bool { session.machineBusy || session.tuiProcessRunning || editing }
    private func presented(_ value: Binding<ModelConnection?>) -> Binding<Bool> {
        Binding(get:{value.wrappedValue != nil},set:{ if !$0 { value.wrappedValue = nil } })
    }

    private var editor: some View {
        VStack(alignment:.leading,spacing:8) {
            TextField(Copy.t("显示名称（选填）","Display name (optional)"),text:$draft.name)
            Picker(Copy.t("协议","Protocol"),selection:$draft.service) {
                ForEach(ModelProtocol.allCases) { Text($0.title).tag($0) }
            }.onChange(of:draft.service) { _,next in if next != .chat || draft.endpoint != "https://api.deepseek.com/chat/completions" { draft.endpoint = next.example }; secret = "" }
            TextField(Copy.t("完整 HTTPS 端点","Full HTTPS endpoint"),text:$draft.endpoint)
                .onChange(of:draft.endpoint) { _,_ in secret = "" }
            Button("DeepSeek Flash") {
                draft.service = .chat
                draft.endpoint = "https://api.deepseek.com/chat/completions"
                draft.model = "deepseek-flash"
                secret = ""
            }.controlSize(.small)
            TextField("Model ID",text:$draft.model)
            SecureField(session.models.contains(where:{$0.credential == draft.credential}) ? Copy.t("已保存，留空沿用原密钥","Saved. Leave empty to keep.") : "API Key",text:$secret)
            Text(Copy.t("编辑期间已暂停剪贴板记录。密钥保存在系统钥匙串，先前的复制记录不会自动清除。","Clipboard monitoring is paused. Keys are kept in Keychain. Earlier clipboard entries remain."))
                .font(.caption).foregroundStyle(Palette.muted)
            HStack {
                Button(Copy.t("保存并使用","Save and use")) {
                    let value = draft, key = secret.trimmingCharacters(in:.whitespacesAndNewlines)
                    Task {
                        do { try await session.saveModel(value,key:key); end() }
                        catch { note = error.localizedDescription }
                    }
                }.disabled(!draft.valid || (secret.isEmpty && !session.models.contains(where:{ $0.id == draft.id && $0.endpoint == draft.endpoint && $0.service == draft.service })))
                Button(Copy.t("取消","Cancel")) { end() }
            }
        }.textFieldStyle(.roundedBorder).disabled(session.machineBusy)
    }

    private func begin() {
        note = nil
        session.modelNote = nil
        secret = ""
        editing = true
        session.enteringKey = true
        session.updateClipboardObserver()
    }
    private func end() {
        secret = ""
        editing = false
        if session.enteringKey {
            session.enteringKey = false
            session.updateClipboardObserver()
        }
    }
}
