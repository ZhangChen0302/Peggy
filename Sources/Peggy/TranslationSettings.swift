import SwiftUI

// Menu-bar apps have no Edit menu to route the standard key equivalents.
class TranslationWindow: NSPanel {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if attachedSheet == nil, !styleMask.contains(.closable), self is ReadPanel, event.keyCode == 13,
           event.modifierFlags.intersection([.command,.shift,.control,.option]) == .command {
            close()
            return true
        }
        if handleToolKey(event) { return true }
        if handleEditingKey(event) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

struct ReadSettings: View {
    let owner: Translator
    @State private var mode: ReadingMode
    @State private var icon: Bool
    @State private var full: Bool
    @State private var advanced: Bool
    @State private var compareAI: Bool
    @State private var checking = false
    @State private var verified = false
    @State private var checkTask: Task<Void, Never>?
    @State private var url: String
    @State private var model: String
    @State private var key = ""
    @State private var deepKey = ""
    @State private var removeDeep = false
    @State private var removeChat = false
    @State private var failure = ""
    init(owner: Translator) {
        self.owner = owner
        _mode = State(initialValue: owner.mode)
        _icon = State(initialValue: owner.showIcon)
        _full = State(initialValue: owner.defaults.bool(forKey: "translation.full"))
        _advanced = State(initialValue: owner.service.valid)
        _compareAI = State(initialValue: owner.compareAI)
        let address = owner.service.resolvedAddress
        _url = State(initialValue: address.hasSuffix("/chat/completions") ? String(address.dropLast("/chat/completions".count)) : address)
        _model = State(initialValue: owner.service.model)
    }
    private var draft: ChatTranslation {
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return ChatTranslation(address: ChatTranslation.endpoint(url), model: name.isEmpty && url.isEmpty ? "gpt-4o-mini" : name)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("划词与显示") {
                    Picker("默认翻译服务", selection: $mode) {
                        ForEach(ReadingMode.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    if mode != .ai && mode != .ask {
                        Toggle("同时显示 AI 译文", isOn: $compareAI)
                            .onChange(of: compareAI) { _, value in if value { advanced = true } }
                    }
                    Toggle("选中文字时显示翻译图标", isOn: $icon)
                    Toggle("默认展开翻译窗口", isOn: $full)
                }
                Section {
                    DisclosureGroup(isExpanded: $advanced) {
                        EmptyView()
                    } label: {
                        Label("服务配置", systemImage: "slider.horizontal.3")
                    }
                } footer: {
                    if !advanced { Text("网易有道支持中英互译。DeepL 通过官网翻译，填写个人密钥后改用 API。") }
                }
                if advanced {
                    Section {
                        if !removeChat {
                            TextField("服务地址", text: $url, prompt: Text("https://api.openai.com/v1"))
                            TextField("模型", text: $model, prompt: Text("gpt-4o-mini"))
                            SecureField("API 密钥", text: $key, prompt: Text(owner.service.resolvedAddress == draft.address ? "留空保留原地址的密钥" : "API Key"))
                            if draft.url?.host == "open.bigmodel.cn" {
                                HStack {
                                    Link("智谱错误码 ↗", destination: URL(string: "https://docs.bigmodel.cn/cn/api/api-code")!)
                                    Spacer()
                                    Link("套餐与密钥说明 ↗", destination: URL(string: "https://docs.bigmodel.cn/cn/coding-plan/faq")!)
                                }
                            }
                            if draft.codingPlan {
                                Text(ChatTranslation.Failure.codingPlan.localizedDescription).foregroundStyle(.orange)
                                Button("改用智谱标准 API") {
                                    url = ChatTranslation.standardGLM
                                    key = ""
                                    mode = .ai
                                }
                            } else {
                                HStack {
                                    Button(checking ? "测试中…" : "测试连接") { testConnection() }.actionHint("发送示例文字测试当前服务").disabled(checking || !draft.valid)
                                    if verified { Label("连接成功", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                                    Spacer()
                                    Text("发送 Hello，可能计费").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        if owner.service.valid { Button(removeChat ? "撤销移除" : "移除服务和密钥") { removeChat.toggle() } }
                    } header: { Label("OpenAI 兼容服务", systemImage: "sparkles") }
                    footer: { Text("填写基础地址即可。设为默认或开启同时翻译后，查询时原文会自动发送给该服务。") }
                    Section {
                        if !removeDeep {
                            SecureField("API 密钥", text: $deepKey, prompt: Text(owner.hasDeepL ? "已保存，留空保留" : "可选"))
                        }
                        HStack {
                            Link("获取 API 密钥 ↗", destination: URL(string: "https://www.deepl.com/your-account/keys")!)
                            Spacer()
                            if owner.hasDeepL { Button(removeDeep ? "撤销移除" : "移除密钥") { removeDeep.toggle() } }
                        }
                    } header: { Label("DeepL", systemImage: "globe") }
                }
            }.formStyle(.grouped).toggleStyle(.switch)
            Divider()
            HStack {
                Text(failure).foregroundStyle(.red).font(.caption).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Spacer()
                Button("取消") { owner.closeSettings() }.keyboardShortcut(.cancelAction)
                Button("保存") { save() }.actionHint("保存翻译设置").keyboardShortcut(.defaultAction)
            }.padding(16)
        }.frame(minWidth: 460, maxWidth: .infinity, minHeight: 310, maxHeight: .infinity)
            .onChange(of: mode) { _, value in if value == .ai { advanced = true } }
            .onChange(of: [url, model, key]) { _, _ in resetTest() }
            .onDisappear { checkTask?.cancel() }
            .onChange(of: advanced) { _, expanded in
                guard let window = owner.preferences else { return }
                guard expanded, window.contentLayoutRect.height < 676 else { return }
                let height = 676.0
                var frame = window.frame
                let change = height - window.contentLayoutRect.height
                frame.origin.y -= change
                frame.size.height += change
                if let screen = window.screen {
                    frame.size.height = min(frame.height, screen.visibleFrame.height)
                }
                window.setFrame(window.constrainFrameRect(frame, to: window.screen), display: true, animate: true)
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .tint(Color.peggyAccent)
    }

    private func resetTest() {
        checkTask?.cancel()
        checking = false
        verified = false
        failure = ""
    }

    private func testConnection() {
        resetTest()
        let client = draft
        let token = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = owner.service
        checking = true
        checkTask = Task {
            do {
                let reuse = token.isEmpty && saved.resolvedAddress == client.address
                let query = ReadingQuery("Hello", target: .chinese)
                let probe = reuse ? ChatTranslation(address: saved.address, model: client.model) : client
                _ = try await probe.translate(query, explain: false, token: reuse ? nil : token)
                guard !Task.isCancelled else { return }
                verified = true
            } catch {
                guard !Task.isCancelled else { return }
                failure = error.localizedDescription
            }
            checking = false
        }
    }

    private func save() {
        let token = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let deep = deepKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let active = !removeChat && (!address.isEmpty || !name.isEmpty || !token.isEmpty)
        if active && name.isEmpty && address.isEmpty { name = "gpt-4o-mini" }
        var next = ChatTranslation(address: active ? ChatTranslation.endpoint(address) : "", model: active ? name : "")
        let automatic = !removeChat && (mode == .ai || (mode != .ask && compareAI))
        if automatic && (!active || !next.valid || next.codingPlan) {
            advanced = true
            failure = next.codingPlan ? ChatTranslation.Failure.codingPlan.localizedDescription : "请先配置可用的 AI 服务。"
            return
        }
        if active && next.address == owner.service.resolvedAddress && token.isEmpty {
            next = ChatTranslation(address: owner.service.address, model: name)
        }
        do {
            if active {
                guard next.valid else { throw ChatTranslation.Failure.setup }
                if next.url?.host == "open.bigmodel.cn" && next.address != owner.service.address && token.isEmpty {
                    failure = "请粘贴智谱标准 API 密钥，编程套餐密钥不能通用。"
                    return
                }
                if next.codingPlan && !token.isEmpty { throw ChatTranslation.Failure.codingPlan }
                if !token.isEmpty { try next.saveKey(token) }
            }
            if removeDeep || !deep.isEmpty {
                try ChatTranslation.deepLCredential.saveKey(removeDeep ? "" : deep)
                owner.defaults.set(!removeDeep, forKey: "translation.deepL")
            }
            if owner.service.valid && owner.service.address != next.address { try owner.service.saveKey("") }
            owner.mode = removeChat && mode == .ai ? .ask : mode
            owner.defaults.set(automatic && mode != .ai, forKey: "translation.compareAI")
            owner.apply(next, icon: icon, full: full)
        } catch { failure = error.localizedDescription }
    }
}
