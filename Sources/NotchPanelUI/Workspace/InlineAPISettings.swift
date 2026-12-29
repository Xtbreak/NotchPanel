import AppKit
import NotchPanelCore
import SwiftUI

/// 使用录音设置页现有的滚动容器。两个分组独立编辑，提交时不带上另一组的草稿或密钥。
struct InlineAPISettings: View {
    @Bindable var store: AppStore
    @ViewState private var asr: ASRConfigurationDraft
    @ViewState private var naming: NamingAPIConfig
    @ViewState private var namingKey = ""
    @ViewState private var asrTest = ConnectionCheck()
    @ViewState private var namingTest = ConnectionCheck()
    @ViewState private var saving: Section?
    @ViewState private var isPresented = false
    private enum Section { case transcription, naming }

    init(store: AppStore) {
        self.store = store
        _asr = ViewState(initialValue: ASRConfigurationDraft(store.settings.asr))
        _naming = ViewState(initialValue: store.settings.naming)
    }

    var body: some View {
        SettingsGroupCard("云端服务", spacing: NotchSpace.xs) {
            transcription
            SettingsRowDivider()
            namingService
        }
        .disabled(store.isSavingAPIConfiguration || saving != nil)
        .onAppear { isPresented = true }
        .onDisappear {
            isPresented = false
            store.transcriptionExpanded = false
            store.namingExpanded = false
            asrTest.reset()
            namingTest.reset()
            asr.keyInput = ""
            namingKey = ""
        }
        .onChange(of: asr) { asrTest.reset() }
        .onChange(of: asr.config.enabled) { _, enabled in
            if !enabled { store.transcriptionExpanded = false }
            else if !asr.hasSavedKey(store.configuredASRAccounts) { store.transcriptionExpanded = true }
        }
        .onChange(of: naming.enabled) { _, enabled in
            if !enabled { store.namingExpanded = false }
            else if !store.hasNamingKey { store.namingExpanded = true }
        }
        .onChange(of: naming) { namingTest.reset() }
        .onChange(of: namingKey) { namingTest.reset() }
    }

    private var transcription: some View {
        let custom = asr.config.profileID != nil
        let doubao = asr.config.dialect == .doubao
        let savedKey = asr.hasSavedKey(store.configuredASRAccounts)
        let busy = store.asrSettingsBusy
        return VStack(alignment: .leading, spacing: 0) {
            serviceRow("语音转文字", expanded: $store.transcriptionExpanded, enabled: $asr.config.enabled, busy: busy) {
                NotchDropdownPicker(options: asr.options, selection: serviceChoice, width: custom ? 140 : 82, isDisabled: busy)
                    .accessibilityLabel("转写服务")
                    .accessibilityValue(asr.config.displayName)
            }
            if busy {
                Text("录音和转写结束后可切换")
                    .font(NotchType.calloutRegular)
                    .foregroundStyle(NotchPalette.textSecondary)
                    .padding(.leading, 18)
                    .padding(.bottom, NotchSpace.xs)
            }
            if store.transcriptionExpanded {
                VStack(alignment: .leading, spacing: NotchSpace.xs) {
                    if custom {
                        customFields
                    } else if !doubao {
                        row("服务区域") {
                            NotchDropdownPicker(options: ASRRegion.allCases.map {
                                NotchDropdownOption(value: $0, title: $0.displayName)
                            }, selection: $asr.region)
                            .accessibilityLabel("千问服务区域")
                            .accessibilityValue(asr.region.displayName)
                        }
                        row("工作空间 ID") {
                            input("工作空间 ID", "选填", $asr.config.workspaceID)
                        }
                    }
                    secretField(.transcription, key: $asr.keyInput, saved: savedKey,
                                prompt: custom ? "输入服务密钥" : doubao ? "输入豆包语音密钥" : "输入百炼密钥")
                        .id(asr.config.keyAccount.rawValue + asr.region.rawValue)
                    if doubao {
                        row("语义顺滑") {
                            Text("清理语气词和重复内容")
                                .font(NotchType.calloutRegular)
                                .foregroundStyle(NotchPalette.textSecondary)
                            Spacer(minLength: 0)
                            SettingsSwitch(title: "清理语气词和重复内容", isOn: $asr.smoothing)
                        }
                        if !custom {
                            row("区分说话人") {
                                Text("在转写中标注发言人编号")
                                    .font(NotchType.calloutRegular)
                                    .foregroundStyle(NotchPalette.textSecondary)
                                Spacer(minLength: 0)
                                SettingsSwitch(title: "区分说话人", isOn: $asr.config.doubaoSpeakerDiarization)
                            }
                        }
                    }
                    if !custom {
                        let link = doubao ? URL(string: "https://console.volcengine.com/speech/new/setting/apikeys")! : qwenURL
                        manageKey(doubao ? "管理豆包语音密钥" : "管理百炼密钥", url: link, model: asr.config.activeModel)
                    }
                }
                .padding(.leading, 18)
                .padding(.bottom, NotchSpace.sm)
                .disabled(busy || (!asr.config.enabled && !custom))
            }
            actions(.transcription, dirty: asr.hasChanges, result: asrTest.result)
        }
    }

    private var serviceChoice: Binding<ASRServiceChoice> {
        Binding(get: { asr.choice }, set: { choice in
            guard choice != asr.choice, !store.asrSettingsBusy else { return }
            asr.choice = choice
            if choice == .add || (asr.config.enabled && !asr.hasSavedKey(store.configuredASRAccounts)) {
                store.transcriptionExpanded = true
            }
        })
    }

    @ViewBuilder private var customFields: some View {
        row("服务名称") { input("服务名称", "例如 团队转写", $asr.profile.name) }
        row("兼容协议") {
            NotchDropdownPicker(options: ASRProvider.allCases.map {
                NotchDropdownOption(value: $0, title: $0.displayName + "实时转写协议",
                                    subtitle: $0 == .qwen ? "Bearer · session.update" : "X-Api-Key · session.create")
            }, selection: $asr.profile.dialect)
            .accessibilityLabel("兼容协议")
            .accessibilityValue(asr.profile.dialect.displayName)
        }
        row("接口地址") { input("转写接口地址", "wss://域名/完整接口路径", $asr.profile.endpoint) }
        row("模型名称") { input("转写模型名称", "填写服务商提供的模型 ID", $asr.profile.model) }
    }

    private var namingService: some View {
        let saved = store.hasNamingKey && naming.baseURL == store.settings.naming.baseURL
        return VStack(alignment: .leading, spacing: 0) {
            serviceRow("智能命名与总结", expanded: $store.namingExpanded, enabled: $naming.enabled) { EmptyView() }
            if store.namingExpanded {
                VStack(alignment: .leading, spacing: NotchSpace.xs) {
                    row("接口地址") {
                        input("命名接口地址", "https://api.deepseek.com/v1", $naming.baseURL)
                    }
                    row("模型名称") { input("命名模型名称", "deepseek-chat", $naming.model) }
                    secretField(.naming, key: $namingKey, saved: saved, prompt: "输入模型密钥")
                    if let console = namingConsoleLink { manageKey(console.title, url: console.url) }
                }
                .padding(.leading, 18)
                .padding(.bottom, NotchSpace.sm)
                .disabled(!naming.enabled)
            }
            actions(.naming, dirty: naming != store.settings.naming || !namingKey.isEmpty,
                    result: namingTest.result)
        }
    }

    private func serviceRow<Picker: View>(
        _ title: String, expanded: Binding<Bool>, enabled: Binding<Bool>, busy: Bool = false,
        @ViewBuilder picker: () -> Picker
    ) -> some View {
        HStack(spacing: 14) {
            APIServiceDisclosure(title: title, expanded: expanded)
            picker()
            Spacer(minLength: 0)
            SettingsSwitch(title: title, isOn: enabled)
                .disabled(busy)
        }
        .frame(minHeight: 46)
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: NotchSpace.xs) {
            Text(title)
                .font(NotchType.callout)
                .foregroundStyle(NotchPalette.textSecondary)
                .frame(width: 72, alignment: .leading)
            content()
        }
        .frame(minHeight: NotchTheme.controlHeight)
    }

    private func input(_ label: String, _ placeholder: String, _ text: Binding<String>) -> some View {
        ObsidianAPITextField(placeholder: placeholder, text: text, disabled: false)
            .accessibilityLabel(label)
    }

    private func secretField(_ section: Section, key: Binding<String>, saved: Bool, prompt: String) -> some View {
        let checking = (section == .transcription ? asrTest.task : namingTest.task) != nil
        let name = section == .transcription ? "转写" : "命名"
        return row("API Key") {
            ObsidianAPISecretField(emptyPlaceholder: prompt, text: key, hasSavedSecret: saved, disabled: false)
                .accessibilityLabel("\(name) API 密钥")
                .accessibilityValue(saved && key.wrappedValue.isEmpty ? "已保存" : "")
            Button(checking ? "测试中…" : "测试连接") { test(section) }
                .buttonStyle(NotchButtonStyle(role: .secondary, compact: true))
                .fixedSize()
                .accessibilityLabel("测试\(name)连接")
                .disabled(checking || (section == .transcription && (!asr.config.enabled || store.asrSettingsBusy)))
        }
    }

    private func manageKey(_ title: String, url: URL, model: String? = nil) -> some View {
        HStack(spacing: NotchSpace.xs) {
            if let model {
                Text(verbatim: model)
                    .font(NotchType.caption)
                    .foregroundStyle(NotchPalette.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            Button(title + " ↗") { NSWorkspace.shared.open(url) }
                .buttonStyle(NotchLinkStyle())
                .notchFocusRing(radius: 4)
                .fixedSize()
        }
        .padding(.leading, 80)
    }

    @ViewBuilder
    private func actions(_ section: Section, dirty: Bool, result: APIConnectionTestResult?) -> some View {
        if dirty || result != nil {
            SettingsRowDivider()
            HStack(spacing: NotchSpace.xs) {
                if let result {
                    Label(result.message, systemImage: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(result.ok ? NotchPalette.success : NotchPalette.danger)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Label("密钥保存在系统钥匙串", systemImage: "lock.fill")
                        .foregroundStyle(NotchPalette.textSecondary)
                }
                Spacer(minLength: 0)
                if dirty {
                    Button("取消") { reset(section) }
                        .buttonStyle(NotchButtonStyle(role: .secondary, compact: true))
                    Button(saving == section ? "保存中…" : "保存配置") { save(section) }
                        .buttonStyle(NotchButtonStyle(role: .primary, compact: true))
                        .disabled(section == .transcription && store.asrSettingsBusy)
                }
            }
            .font(NotchType.calloutRegular)
            .padding(.vertical, NotchSpace.xs)
        }
    }

    private func reset(_ section: Section) {
        if section == .transcription {
            store.transcriptionExpanded = false
            asrTest.reset()
            asr = ASRConfigurationDraft(store.settings.asr)
        } else {
            store.namingExpanded = false
            namingTest.reset()
            naming = store.settings.naming
            namingKey = ""
        }
    }

    private func checkDraft(_ section: Section) -> Bool {
        if section == .transcription, let error = asr.validationError(accounts: store.configuredASRAccounts) {
            store.transcriptionExpanded = true
            asrTest.result = .failure(.endpoint, customMessage: error)
            return false
        }
        return true
    }

    private func save(_ section: Section) {
        guard saving == nil, checkDraft(section) else { return }
        saving = section
        let transcription = section == .transcription
        if transcription { asrTest.reset() } else { namingTest.reset() }
        Task {
            let success = await store.saveAPIConfiguration(
                asr: transcription ? asr.normalized : store.settings.asr,
                asrKeyInput: transcription ? asr.keyInput : "",
                naming: transcription ? store.settings.naming : naming,
                namingKeyInput: transcription ? "" : namingKey
            )
            saving = nil
            guard isPresented else { return }
            if success { reset(section) }
            else {
                let result = APIConnectionTestResult.failure(.service, customMessage: store.transientNotice ?? "配置保存失败")
                if transcription { asrTest.result = result } else { namingTest.result = result }
            }
        }
    }

    private func test(_ section: Section) {
        guard checkDraft(section) else { return }
        let service = store.services.cloudAIService
        if section == .transcription {
            let config = asr.normalized, key = asr.keyInput
            asrTest.reset()
            asrTest.task = Task {
                let result = await service.testASRConnection(overrideKey: key, config: config)
                guard !Task.isCancelled else { return }
                asrTest.result = result
                asrTest.task = nil
            }
        } else {
            let config = naming, key = namingKey
            namingTest.reset()
            namingTest.task = Task {
                let result = await service.testNamingConnection(overrideKey: key, config: config)
                guard !Task.isCancelled else { return }
                namingTest.result = result
                namingTest.task = nil
            }
        }
    }

    private struct ConnectionCheck {
        var task: Task<Void, Never>?
        var result: APIConnectionTestResult?
        mutating func reset() {
            task?.cancel()
            task = nil
            result = nil
        }
    }

    private var qwenURL: URL {
        switch asr.config.region {
        case .chinaMainland: URL(string: "https://bailian.console.aliyun.com/cn-beijing/?tab=app#/api-key")!
        case .international: URL(string: "https://modelstudio.console.alibabacloud.com/?tab=app#/api-key")!
        }
    }

    private var namingConsoleLink: (title: String, url: URL)? {
        let host = URL(string: naming.baseURL.trimmingCharacters(in: .whitespacesAndNewlines))?.host()?.lowercased() ?? ""
        if host.contains("openai.com") { return ("管理 OpenAI 密钥", URL(string: "https://platform.openai.com/api-keys")!) }
        if host.contains("dashscope") || host.contains("aliyun") { return ("管理百炼密钥", qwenURL) }
        if host.isEmpty || host.contains("deepseek.com") {
            return ("管理 DeepSeek 密钥", URL(string: "https://platform.deepseek.com/api_keys")!)
        }
        return URL(string: "https://\(host)").map { ("打开服务商网页", $0) }
    }
}
