import AppKit
import NotchPanelCore
import SwiftUI

/// 语音转写与智能命名 API 配置浮层：双列等高布局，完整呈现全部字段且避开顶部物理刘海。
public struct APIConfigSheetView: View {
    @Bindable public var store: AppStore
    public let onClose: () -> Void
    private let compact: Bool
    private let stacked: Bool

    @ViewState private var asrConfig: ASRConfig
    @ViewState private var asrKeyInput: String = ""
    @ViewState private var namingConfig: NamingAPIConfig
    @ViewState private var namingKeyInput: String = ""

    @ViewState private var asrTestResult: APIConnectionTestResult?
    @ViewState private var namingTestResult: APIConnectionTestResult?
    @ViewState private var asrTestTask: Task<Void, Never>?
    @ViewState private var namingTestTask: Task<Void, Never>?
    @ViewState private var latestTest: SecretAccount?
    @ViewState private var isSaving = false
    @ViewState private var saveError: String?
    @ViewState private var isPresented = false

    public init(store: AppStore, compact: Bool = false, stacked: Bool = false, onClose: @escaping () -> Void) {
        self.store = store
        self.compact = compact
        self.stacked = stacked
        self.onClose = onClose
        _asrConfig = ViewState(initialValue: store.settings.asr)
        _namingConfig = ViewState(initialValue: store.settings.naming)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            headerBar
            // 高度随提醒、窗口和系统滚动条变化时保持同一组原生输入框与编辑光标。
            ScrollView(.vertical) { columns }
                .notchScroll(trailingGutter: NotchSpace.xs)
                .frame(maxHeight: stacked ? .infinity : compact ? 162 : 220)
            SettingsRowDivider()
            footerBar
        }
        .padding(.horizontal, NotchSpace.md)
        .padding(.vertical, compact ? NotchSpace.xs : NotchSpace.sm)
        .frame(maxWidth: 748)
        .notchFloatingSurface(cornerRadius: NotchRadius.panel, useMaterial: false)
        .padding(.horizontal, NotchSpace.md)
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .contain)
        .disabled(isSaving)
        .onAppear { isPresented = true }
        .onDisappear {
            isPresented = false
            cancelTest(.asrAPIKey)
            cancelTest(.namingAPIKey)
        }
        .onChange(of: asrConfig) { cancelTest(.asrAPIKey) }
        .onChange(of: asrKeyInput) { cancelTest(.asrAPIKey) }
        .onChange(of: namingConfig) { cancelTest(.namingAPIKey) }
        .onChange(of: namingKeyInput) { cancelTest(.namingAPIKey) }
    }

    private var columns: some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: NotchSpace.xs))
            : AnyLayout(HStackLayout(alignment: .top, spacing: NotchSpace.sm))
        return layout {
            asrSection
            namingSection
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: NotchSpace.xs) {
            Text("语音转写与智能命名 API")
                .font(NotchType.title)
                .accessibilityAddTraits(.isHeader)
                .foregroundStyle(NotchPalette.textPrimary)
            Spacer()
            NotchIconButton(systemName: "xmark", size: 26, helpText: "关闭 (Esc)", action: onClose)
                .accessibilityLabel("关闭 API 配置")
        }
    }

    private var asrSection: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            sectionHeader(title: "通义百炼实时转写", symbol: "waveform", isOn: $asrConfig.enabled)

            VStack(alignment: .leading, spacing: compact ? 5 : NotchSpace.xs) {
                labeledField(
                    label: "服务区域",
                    badge: nil,
                    isOptional: false
                ) {
                    NotchDropdownPicker(
                        options: ASRRegion.allCases.map {
                            NotchDropdownOption(value: $0, title: $0.displayName)
                        },
                        selection: $asrConfig.region,
                        width: nil
                    )
                    .accessibilityLabel("服务区域")
                    .accessibilityValue(asrConfig.region.displayName)
                }

                labeledField(label: "工作空间 ID", badge: nil, isOptional: true) {
                    ObsidianAPITextField(
                        placeholder: "选填",
                        text: $asrConfig.workspaceID,
                        disabled: !asrConfig.enabled
                    )
                    .accessibilityLabel("工作空间 ID")
                    .accessibilityHint("选填")
                }

                labeledField(
                    label: "DashScope API Key",
                    badge: store.hasASRKey && asrKeyInput.isEmpty ? "已保存" : nil,
                    isOptional: false,
                    linkTitle: "管理百炼密钥 ↗",
                    onOpenLink: { openURL(asrConsoleURL) }
                ) {
                    HStack(spacing: 7) {
                        ObsidianAPISecretField(
                            emptyPlaceholder: "输入 sk- 开头的密钥",
                            text: $asrKeyInput,
                            hasSavedSecret: store.hasASRKey,
                            disabled: !asrConfig.enabled
                        )
                        .accessibilityLabel("百炼 API 密钥")
                        testButton(
                            isTesting: asrTestTask != nil,
                            result: asrTestResult,
                            disabled: !asrConfig.enabled || asrTestTask != nil
                        ) {
                            testASR()
                        }
                    }
                }
            }
            .disabled(!asrConfig.enabled)
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(compact ? NotchSpace.xs : NotchSpace.sm)
        .obsidianCard(cornerRadius: NotchRadius.l)
    }

    private var namingSection: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            sectionHeader(title: "智能命名与总结模型", symbol: "sparkles", isOn: $namingConfig.enabled)

            VStack(alignment: .leading, spacing: compact ? 5 : NotchSpace.xs) {
                labeledField(label: compact ? "接口地址" : "接口 Base URL", badge: nil, isOptional: false) {
                    ObsidianAPITextField(
                        placeholder: "https://api.deepseek.com/v1",
                        text: $namingConfig.baseURL,
                        disabled: !namingConfig.enabled
                    )
                    .accessibilityLabel("接口地址")
                }

                labeledField(label: "模型名称", badge: nil, isOptional: false) {
                    ObsidianAPITextField(
                        placeholder: "deepseek-chat",
                        text: $namingConfig.model,
                        disabled: !namingConfig.enabled
                    )
                    .accessibilityLabel("模型名称")
                }

                labeledField(
                    label: "模型 API Key",
                    badge: store.hasNamingKey && namingKeyInput.isEmpty ? "已保存" : nil,
                    isOptional: false,
                    linkTitle: namingConsoleLink.title,
                    onOpenLink: { openURL(namingConsoleLink.url) }
                ) {
                    HStack(spacing: 7) {
                        ObsidianAPISecretField(
                            emptyPlaceholder: "输入模型 API Key",
                            text: $namingKeyInput,
                            hasSavedSecret: store.hasNamingKey,
                            disabled: !namingConfig.enabled
                        )
                        .accessibilityLabel("模型 API 密钥")
                        testButton(
                            isTesting: namingTestTask != nil,
                            result: namingTestResult,
                            disabled: !namingConfig.enabled || namingTestTask != nil
                        ) {
                            testNaming()
                        }
                    }
                }
            }
            .disabled(!namingConfig.enabled)
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(compact ? NotchSpace.xs : NotchSpace.sm)
        .obsidianCard(cornerRadius: NotchRadius.l)
    }

    private var footerBar: some View {
        HStack(spacing: NotchSpace.xs) {
            feedbackLabel
                .font(NotchType.calloutRegular)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("取消", action: onClose)
                .buttonStyle(NotchButtonStyle(role: .secondary))
            Button(isSaving ? "保存中…" : "保存配置", action: save)
                .buttonStyle(NotchButtonStyle(role: .primary))
                .keyboardShortcut("s", modifiers: .command)
        }
    }

    @ViewBuilder
    private var feedbackLabel: some View {
        if let saveError {
            Label(saveError, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(NotchPalette.danger)
                .help(saveError)
        } else if let latestTest, let result = latestTest == .asrAPIKey ? asrTestResult : namingTestResult {
            let name = latestTest == .asrAPIKey ? "实时转写" : "智能命名"
            Label("\(name) · \(result.message)", systemImage: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(result.ok ? NotchPalette.success : NotchPalette.danger)
                .help(result.message)
        } else {
            Label("密钥保存在系统钥匙串中", systemImage: "lock.fill")
                .foregroundStyle(NotchPalette.textSecondary)
        }
    }

    private func save() {
        guard !isSaving else { return }
        cancelTest(.asrAPIKey)
        cancelTest(.namingAPIKey)
        isSaving = true
        Task {
            let saved = await store.saveAPIConfiguration(
                asr: asrConfig,
                asrKeyInput: asrKeyInput,
                naming: namingConfig,
                namingKeyInput: namingKeyInput
            )
            isSaving = false
            guard isPresented else { return }
            if saved {
                onClose()
            } else {
                saveError = store.transientNotice ?? "配置保存失败，请重试"
            }
        }
    }

    private func sectionHeader(title: String, symbol: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: NotchSpace.xs) {
            NotchMedallion(
                symbol: symbol,
                tint: isOn.wrappedValue ? NotchPalette.accent : NotchPalette.textTertiary,
                size: 24
            )
            Text(title)
                .font(NotchType.bodySemibold)
                .foregroundStyle(NotchPalette.textPrimary)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)

            SettingsSwitch(title: title, isOn: isOn, showsStatus: true)
        }
    }

    private func labeledField<Field: View>(
        label: String,
        badge: String?,
        isOptional: Bool,
        linkTitle: String? = nil,
        onOpenLink: (() -> Void)? = nil,
        @ViewBuilder field: () -> Field
    ) -> some View {
        // 只换排布方向，保留原生输入框、选区和当前编辑内容。
        let horizontal = compact && linkTitle == nil
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: NotchSpace.xs))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: NotchSpace.xxs))
        return layout {
            HStack(spacing: 6) {
                Text(label)
                    .font(NotchType.captionMedium)
                    .foregroundStyle(NotchPalette.textSecondary)
                if isOptional && !horizontal {
                    Text("可选")
                        .font(NotchType.caption)
                        .foregroundStyle(NotchPalette.textTertiary)
                }
                if let badge {
                    Text(badge)
                        .font(NotchType.captionMedium)
                        .foregroundStyle(NotchPalette.success)
                }
                if !horizontal { Spacer(minLength: NotchSpace.xxs) }
                if let linkTitle, let onOpenLink {
                    Button(linkTitle, action: onOpenLink)
                        .buttonStyle(NotchLinkStyle())
                        .notchFocusRing(radius: 4)
                        .lineLimit(1)
                }
            }
            .fixedSize(horizontal: horizontal, vertical: false)
            .frame(minWidth: horizontal ? 50 : nil, alignment: .leading)
            .frame(minHeight: 15)
            field()
        }
    }

    private var asrConsoleURL: URL {
        switch asrConfig.region {
        case .chinaMainland:
            return URL(string: "https://bailian.console.aliyun.com/cn-beijing/?tab=app#/api-key")!
        case .international:
            return URL(string: "https://modelstudio.console.alibabacloud.com/?tab=app#/api-key")!
        }
    }

    private var namingConsoleLink: (title: String, url: URL) {
        let host = URL(string: namingConfig.baseURL.trimmingCharacters(in: .whitespacesAndNewlines))?.host()?.lowercased() ?? ""
        if host.contains("openai.com") {
            return ("管理 OpenAI 密钥 ↗", URL(string: "https://platform.openai.com/api-keys")!)
        }
        if host.contains("dashscope") || host.contains("aliyun") {
            return ("管理百炼密钥 ↗", asrConsoleURL)
        }
        if host.isEmpty || host.contains("deepseek.com") {
            return ("管理 DeepSeek 密钥 ↗", URL(string: "https://platform.deepseek.com/api_keys")!)
        }
        if let fallback = URL(string: "https://\(host)") {
            return ("打开服务商网页 ↗", fallback)
        }
        return ("管理 DeepSeek 密钥 ↗", URL(string: "https://platform.deepseek.com/api_keys")!)
    }

    private func openURL(_ url: URL) { NSWorkspace.shared.open(url) }

    private func testButton(
        isTesting: Bool,
        result: APIConnectionTestResult?,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let label: String = {
            if isTesting { return "测试中" }
            if let result { return result.ok ? "已连通" : "重试连接" }
            return "测试连接"
        }()
        return Button(action: action) {
            Text(label)
                .frame(width: 52)
        }
        .buttonStyle(NotchButtonStyle(role: .secondary, compact: true))
        .disabled(disabled)
        .help(result?.message ?? "测试连接")
    }

    private func cancelTest(_ account: SecretAccount) {
        saveError = nil
        if latestTest == account { latestTest = nil }
        switch account {
        case .asrAPIKey:
            asrTestTask?.cancel()
            asrTestTask = nil
            asrTestResult = nil
        case .namingAPIKey:
            namingTestTask?.cancel()
            namingTestTask = nil
            namingTestResult = nil
        }
    }

    private func testASR() {
        cancelTest(.asrAPIKey)
        let key = asrKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = asrConfig
        asrTestTask = Task {
            let result = await store.services.cloudAIService.testASRConnection(
                overrideKey: key.isEmpty ? nil : key, config: config
            )
            guard !Task.isCancelled else { return }
            asrTestResult = result
            latestTest = .asrAPIKey
            asrTestTask = nil
        }
    }

    private func testNaming() {
        cancelTest(.namingAPIKey)
        let key = namingKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = namingConfig
        namingTestTask = Task {
            let result = await store.services.cloudAIService.testNamingConnection(
                overrideKey: key.isEmpty ? nil : key, config: config
            )
            guard !Task.isCancelled else { return }
            namingTestResult = result
            latestTest = .namingAPIKey
            namingTestTask = nil
        }
    }
}
