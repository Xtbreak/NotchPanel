import AppKit
import NotchPanelCore
import SwiftUI

/// 语音转写与智能命名 API 配置浮层：双列等高布局，完整呈现全部字段且避开顶部物理刘海。
public struct APIConfigSheetView: View {
    @Bindable public var store: AppStore
    public let onClose: () -> Void

    @ViewState private var asrConfig: ASRConfig
    @ViewState private var asrKeyInput: String = ""
    @ViewState private var namingConfig: NamingAPIConfig
    @ViewState private var namingKeyInput: String = ""

    @ViewState private var asrTestResult: APIConnectionTestResult?
    @ViewState private var namingTestResult: APIConnectionTestResult?
    @ViewState private var isTestingASR = false
    @ViewState private var isTestingNaming = false

    public init(store: AppStore, onClose: @escaping () -> Void) {
        self.store = store
        self.onClose = onClose
        _asrConfig = ViewState(initialValue: store.settings.asr)
        _namingConfig = ViewState(initialValue: store.settings.naming)
    }

    private var dialogSurface: Color {
        Color(red: 0.094, green: 0.102, blue: 0.114)
    }

    private var sectionSurface: Color {
        Color(red: 0.122, green: 0.131, blue: 0.145)
    }

    private var inputSurface: Color {
        Color(red: 0.067, green: 0.072, blue: 0.082)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar

            HStack(alignment: .top, spacing: 10) {
                asrSection
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                namingSection
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .fixedSize(horizontal: false, vertical: true)

            Rectangle()
                .fill(NotchTheme.subtleBorder)
                .frame(height: 0.5)

            footerBar
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(width: 748)
        .fixedSize(horizontal: false, vertical: true)
        .background(dialogSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.11), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.58), radius: 22, x: 0, y: 12)
        .preferredColorScheme(.dark)
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("语音转写与智能命名 API")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(NotchTheme.textPrimary)
                Text("两项服务独立开关，未开启时不会发起任何外部网络请求")
                    .font(.system(size: 10.5))
                    .foregroundStyle(NotchTheme.textSecondary)
            }
            Spacer()
            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(NotchTheme.textSecondary)
                    .frame(width: 24, height: 24)
                    .background(Color.white.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .help("关闭 (Esc)")
        }
    }

    private var asrSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: "通义百炼实时转写",
                subtitle: "录音过程中流式输出文字",
                isOn: $asrConfig.enabled
            )

            VStack(alignment: .leading, spacing: 9) {
                labeledField(
                    label: "服务区域",
                    hint: "需与百炼控制台所属地域一致",
                    badge: nil,
                    isOptional: false
                ) {
                    NotchDropdownPicker(
                        options: ASRRegion.allCases.map {
                            NotchDropdownOption(value: $0, title: $0.displayName)
                        },
                        selection: $asrConfig.region,
                        width: 325,
                        isDisabled: !asrConfig.enabled
                    )
                }

                labeledField(
                    label: "DashScope API Key",
                    hint: nil,
                    badge: store.hasASRKey ? "已存 Keychain" : nil,
                    isOptional: false,
                    linkTitle: "管理百炼 API Key ↗",
                    onOpenLink: { openURL(asrConsoleURL) }
                ) {
                    HStack(spacing: 7) {
                        obsidianSecureField(
                            placeholder: store.hasASRKey ? "留空沿用已保存密钥" : "输入 sk- 开头的百炼密钥",
                            text: $asrKeyInput,
                            disabled: !asrConfig.enabled
                        )
                        testButton(isTesting: isTestingASR, disabled: !asrConfig.enabled || isTestingASR) {
                            testASR()
                        }
                    }
                }

                labeledField(label: "工作空间 ID", hint: nil, badge: nil, isOptional: true) {
                    obsidianTextField(
                        placeholder: "仅企业或子空间账号需要填写",
                        text: $asrConfig.workspaceID,
                        disabled: !asrConfig.enabled
                    )
                }

                if let result = asrTestResult {
                    testResultBanner(result)
                }
            }
            .opacity(asrConfig.enabled ? 1.0 : 0.48)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .background(sectionSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.055), lineWidth: 0.6)
        )
    }

    private var namingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: "智能命名与分组模型",
                subtitle: "兼容 OpenAI Chat Completions 协议",
                isOn: $namingConfig.enabled
            )

            VStack(alignment: .leading, spacing: 9) {
                labeledField(label: "接口 Base URL", hint: nil, badge: nil, isOptional: false) {
                    obsidianTextField(
                        placeholder: "https://api.deepseek.com/v1",
                        text: $namingConfig.baseURL,
                        disabled: !namingConfig.enabled
                    )
                }

                labeledField(label: "模型名称", hint: nil, badge: nil, isOptional: false) {
                    obsidianTextField(
                        placeholder: "deepseek-chat",
                        text: $namingConfig.model,
                        disabled: !namingConfig.enabled
                    )
                }

                labeledField(
                    label: "模型 API Key",
                    hint: nil,
                    badge: store.hasNamingKey ? "已存 Keychain" : nil,
                    isOptional: false,
                    linkTitle: namingConsoleLink.title,
                    onOpenLink: { openURL(namingConsoleLink.url) }
                ) {
                    HStack(spacing: 7) {
                        obsidianSecureField(
                            placeholder: store.hasNamingKey ? "留空沿用已保存密钥" : "输入模型服务 API Key",
                            text: $namingKeyInput,
                            disabled: !namingConfig.enabled
                        )
                        testButton(isTesting: isTestingNaming, disabled: !namingConfig.enabled || isTestingNaming) {
                            testNaming()
                        }
                    }
                }

                if let result = namingTestResult {
                    testResultBanner(result)
                }
            }
            .opacity(namingConfig.enabled ? 1.0 : 0.48)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .background(sectionSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.055), lineWidth: 0.6)
        )
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "key.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(NotchTheme.contextNormal.opacity(0.88))
                Text("密钥仅存入系统 Keychain，不写入本地配置文件")
                    .font(.system(size: 11))
                    .foregroundStyle(NotchTheme.textSecondary)
            }

            Spacer()

            Button("取消") {
                onClose()
            }
            .buttonStyle(NotchPillButtonStyle(prominent: false))

            Button("保存配置") {
                Task {
                    await store.saveAPIConfiguration(
                        asr: asrConfig,
                        asrKeyInput: asrKeyInput,
                        naming: namingConfig,
                        namingKeyInput: namingKeyInput
                    )
                    onClose()
                }
            }
            .buttonStyle(NotchPillButtonStyle(prominent: true))
        }
    }

    private func sectionHeader(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 6) {
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(NotchTheme.textPrimary)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(NotchTheme.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Text(isOn.wrappedValue ? "已开启" : "未开启")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(isOn.wrappedValue ? NotchTheme.contextNormal : NotchTheme.textTertiary)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2)
                .background(
                    (isOn.wrappedValue ? NotchTheme.contextNormal.opacity(0.14) : Color.white.opacity(0.04)),
                    in: Capsule()
                )

            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(NotchTheme.contextNormal)
        }
    }

    private func labeledField<Field: View>(
        label: String,
        hint: String?,
        badge: String?,
        isOptional: Bool,
        linkTitle: String? = nil,
        onOpenLink: (() -> Void)? = nil,
        @ViewBuilder field: () -> Field
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(NotchTheme.textSecondary)
                if isOptional {
                    Text("可选")
                        .font(.system(size: 9.5))
                        .foregroundStyle(NotchTheme.textTertiary)
                }
                if let badge {
                    Text(badge)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(NotchTheme.contextNormal)
                }
                Spacer(minLength: 4)
                if let linkTitle, let onOpenLink {
                    Button(linkTitle, action: onOpenLink)
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(NotchTheme.quotaNormal)
                        .lineLimit(1)
                } else if let hint {
                    Text(hint)
                        .font(.system(size: 9.5))
                        .foregroundStyle(NotchTheme.textTertiary)
                        .lineLimit(1)
                }
            }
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
            return ("管理 OpenAI API Key ↗", URL(string: "https://platform.openai.com/api-keys")!)
        }
        if host.contains("dashscope") || host.contains("aliyun") {
            return ("管理百炼 API Key ↗", asrConsoleURL)
        }
        if host.isEmpty || host.contains("deepseek.com") {
            return ("管理 DeepSeek API Key ↗", URL(string: "https://platform.deepseek.com/api_keys")!)
        }
        if let fallback = URL(string: "https://\(host)") {
            return ("打开服务商网页 ↗", fallback)
        }
        return ("管理 DeepSeek API Key ↗", URL(string: "https://platform.deepseek.com/api_keys")!)
    }

    private func openURL(_ url: URL) { NSWorkspace.shared.open(url) }

    private func obsidianInputShell<Content: View>(disabled: Bool, @ViewBuilder content: () -> Content) -> some View {
        content()
            .textFieldStyle(.plain)
            .font(.system(size: 11.5))
            .foregroundStyle(NotchTheme.textPrimary)
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(inputSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.white.opacity(disabled ? 0.04 : 0.08), lineWidth: 0.7)
            )
            .iBeamCursor(enabled: !disabled)
            .disabled(disabled)
    }

    private func obsidianTextField(placeholder: String, text: Binding<String>, disabled: Bool) -> some View {
        obsidianInputShell(disabled: disabled) { TextField(placeholder, text: text) }
    }

    private func obsidianSecureField(placeholder: String, text: Binding<String>, disabled: Bool) -> some View {
        obsidianInputShell(disabled: disabled) { SecureField(placeholder, text: text) }
    }

    private func testButton(isTesting: Bool, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(isTesting ? "测试中" : "测试连接")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(disabled ? NotchTheme.textTertiary : NotchTheme.textPrimary)
                .frame(width: 72, height: 30)
                .background(
                    Color.white.opacity(disabled ? 0.04 : 0.08),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.white.opacity(disabled ? 0.04 : 0.09), lineWidth: 0.7)
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private func testResultBanner(_ result: APIConnectionTestResult) -> some View {
        HStack(spacing: 6) {
            Image(systemName: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(result.ok ? NotchTheme.contextNormal : NotchTheme.criticalCoral)
            Text(result.message)
                .font(.system(size: 10.5))
                .foregroundStyle(result.ok ? NotchTheme.contextNormal : NotchTheme.criticalCoral)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8.5)
        .padding(.vertical, 5)
        .background(
            (result.ok ? NotchTheme.contextNormal : NotchTheme.criticalCoral).opacity(0.11),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
    }

    private func testASR() {
        isTestingASR = true
        asrTestResult = nil
        let key = asrKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = asrConfig
        Task {
            let res = await store.services.cloudAIService.testASRConnection(
                overrideKey: key.isEmpty ? nil : key,
                config: config
            )
            asrTestResult = res
            isTestingASR = false
        }
    }

    private func testNaming() {
        isTestingNaming = true
        namingTestResult = nil
        let key = namingKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = namingConfig
        Task {
            let res = await store.services.cloudAIService.testNamingConnection(
                overrideKey: key.isEmpty ? nil : key,
                config: config
            )
            namingTestResult = res
            isTestingNaming = false
        }
    }
}
