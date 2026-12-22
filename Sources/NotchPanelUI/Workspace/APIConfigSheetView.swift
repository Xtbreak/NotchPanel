import NotchPanelCore
import SwiftUI

public struct APIConfigSheetView: View {
    @Bindable public var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @ViewState private var asrConfig: ASRConfig
    @ViewState private var asrKeyInput: String = ""
    @ViewState private var namingConfig: NamingAPIConfig
    @ViewState private var namingKeyInput: String = ""

    @ViewState private var asrTestResult: APIConnectionTestResult?
    @ViewState private var namingTestResult: APIConnectionTestResult?
    @ViewState private var isTestingASR = false
    @ViewState private var isTestingNaming = false

    public init(store: AppStore) {
        self.store = store
        _asrConfig = ViewState(initialValue: store.settings.asr)
        _namingConfig = ViewState(initialValue: store.settings.naming)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("AI 转写与智能命名 API 配置")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(NotchTheme.textPrimary)
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(NotchTheme.textSecondary)
            }

            ScrollView {
                VStack(spacing: 10) {
                    asrSection
                    namingSection
                }
            }

            HStack {
                Text("密钥仅存入系统 Keychain，不写入本地配置文件。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(NotchTheme.textTertiary)
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(NotchPillButtonStyle(prominent: false))
                Button("保存配置") {
                    Task {
                        await store.saveAPIConfiguration(
                            asr: asrConfig,
                            asrKeyInput: asrKeyInput,
                            naming: namingConfig,
                            namingKeyInput: namingKeyInput
                        )
                        dismiss()
                    }
                }
                .buttonStyle(NotchPillButtonStyle(prominent: true))
            }
        }
        .padding(16)
        .frame(width: 486, height: 432)
        .background(NotchTheme.canvasGraphite)
        .preferredColorScheme(.dark)
    }

    private var asrSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("通义百炼实时转写")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Toggle("", isOn: $asrConfig.enabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            HStack {
                Text("服务区域")
                    .font(.system(size: 11.5))
                    .foregroundStyle(NotchTheme.textSecondary)
                Spacer()
                NotchDropdownPicker(
                    options: ASRRegion.allCases.map {
                        NotchDropdownOption(value: $0, title: $0.displayName)
                    },
                    selection: $asrConfig.region,
                    width: 176,
                    isDisabled: !asrConfig.enabled
                )
            }

            HStack {
                SecureField(store.hasASRKey ? "已保存在 Keychain（留空沿用现有密钥）" : "输入 DashScope API Key", text: $asrKeyInput)
                    .textFieldStyle(.roundedBorder)
                    .disabled(!asrConfig.enabled)

                Button(isTestingASR ? "测试中..." : "测试连接") {
                    testASR()
                }
                .buttonStyle(NotchPillButtonStyle(prominent: false))
                .disabled(!asrConfig.enabled || isTestingASR)
            }

            TextField("工作空间 ID（可选）", text: $asrConfig.workspaceID)
                .textFieldStyle(.roundedBorder)
                .disabled(!asrConfig.enabled)

            if let result = asrTestResult {
                testResultBanner(result)
            }
        }
        .padding(12)
        .obsidianCard(cornerRadius: NotchTheme.cardCornerRadius)
    }

    private var namingSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("智能命名与分组模型（OpenAI 兼容）")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Toggle("", isOn: $namingConfig.enabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            TextField("接口 Base URL", text: $namingConfig.baseURL)
                .textFieldStyle(.roundedBorder)
                .disabled(!namingConfig.enabled)

            TextField("模型名称", text: $namingConfig.model)
                .textFieldStyle(.roundedBorder)
                .disabled(!namingConfig.enabled)

            HStack {
                SecureField(store.hasNamingKey ? "已保存在 Keychain（留空沿用现有密钥）" : "输入模型 API Key", text: $namingKeyInput)
                    .textFieldStyle(.roundedBorder)
                    .disabled(!namingConfig.enabled)

                Button(isTestingNaming ? "测试中..." : "测试连接") {
                    testNaming()
                }
                .buttonStyle(NotchPillButtonStyle(prominent: false))
                .disabled(!namingConfig.enabled || isTestingNaming)
            }

            if let result = namingTestResult {
                testResultBanner(result)
            }
        }
        .padding(12)
        .obsidianCard(cornerRadius: NotchTheme.cardCornerRadius)
    }

    private func testResultBanner(_ result: APIConnectionTestResult) -> some View {
        HStack(spacing: 6) {
            Image(systemName: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(result.ok ? NotchTheme.contextNormal : NotchTheme.criticalCoral)
            Text(result.message)
                .font(.system(size: 11))
                .foregroundStyle(result.ok ? NotchTheme.contextNormal : NotchTheme.criticalCoral)
        }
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
