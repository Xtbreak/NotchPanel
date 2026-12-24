import AppKit
import NotchPanelCore
import SwiftUI

/// 录音总结到笔记配置与生成浮层：左侧切换/新增样式预设，右侧自由编辑提示词，底部单行零位移状态反馈。
public struct RecordingSummarySheetView: View {
    @Bindable public var store: AppStore
    public let recording: RecordingItem
    public let onClose: () -> Void

    @ViewState private var presets: [SummaryPromptPreset]
    @ViewState private var selectedID: String
    @ViewState private var hoveredPresetID: String?
    @ViewState private var isGenerating = false
    @ViewState private var statusMessage: (isError: Bool, text: String)?

    public init(store: AppStore, recording: RecordingItem, onClose: @escaping () -> Void) {
        self.store = store
        self.recording = recording
        self.onClose = onClose
        let initialPresets = store.settings.summaryPresets.isEmpty
            ? SummaryPromptPreset.builtInDefaults
            : store.settings.summaryPresets
        let initialSelected = initialPresets.contains(where: { $0.id == store.settings.selectedSummaryPresetID })
            ? store.settings.selectedSummaryPresetID
            : initialPresets[0].id
        _presets = ViewState(initialValue: initialPresets)
        _selectedID = ViewState(initialValue: initialSelected)
    }

    private var selectedIndex: Int {
        presets.firstIndex(where: { $0.id == selectedID }) ?? 0
    }

    private var selectedPreset: SummaryPromptPreset {
        presets[selectedIndex]
    }

    private var builtInOriginal: SummaryPromptPreset? {
        SummaryPromptPreset.builtInDefaults.first(where: { $0.id == selectedPreset.id })
    }

    private var isBuiltInModified: Bool {
        guard let original = builtInOriginal else { return false }
        return original.name != selectedPreset.name
            || original.systemPrompt != selectedPreset.systemPrompt
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            headerBar

            HStack(alignment: .top, spacing: 10) {
                presetSidebar
                    .frame(width: 212)
                presetEditorPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: 236)

            Rectangle()
                .fill(NotchTheme.subtleBorder)
                .frame(height: 0.5)

            footerBar
        }
        .padding(.horizontal, NotchSpace.md)
        .padding(.vertical, 14)
        .frame(width: 752)
        .fixedSize(horizontal: false, vertical: true)
        .notchFloatingSurface(cornerRadius: NotchRadius.l, useMaterial: false)
        .preferredColorScheme(.dark)
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: NotchSpace.xs) {
            Text("总结录音到笔记")
                .font(NotchType.headline)
                .foregroundStyle(NotchPalette.textPrimary)
            Text(recording.title)
                .font(NotchType.caption)
                .foregroundStyle(NotchPalette.textTertiary)
                .lineLimit(1)
            Spacer()
            NotchIconButton(systemName: "xmark", size: 26, helpText: "关闭 (Esc)") {
                if !isGenerating {
                    persistPresets()
                    onClose()
                }
            }
            .disabled(isGenerating)
        }
    }

    private var presetSidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("总结样式")
                    .font(NotchType.calloutSemibold)
                    .foregroundStyle(NotchPalette.textPrimary)
                Spacer()
                Button {
                    addCustomPreset()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("新建")
                            .font(NotchType.captionMedium)
                    }
                    .foregroundStyle(NotchPalette.accent)
                }
                .buttonStyle(.plain)
                .disabled(isGenerating)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 4) {
                    ForEach(presets) { preset in
                        presetRow(preset)
                    }
                }
            }
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .obsidianCard(cornerRadius: NotchRadius.m)
    }

    private func presetRow(_ preset: SummaryPromptPreset) -> some View {
        let selected = preset.id == selectedID
        let hovered = hoveredPresetID == preset.id
        let shape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
        return HStack(spacing: 6) {
            Capsule(style: .continuous)
                .fill(selected ? NotchPalette.accent : Color.clear)
                .frame(width: 2, height: 16)

            Text(preset.name.isEmpty ? "未命名样式" : preset.name)
                .font(selected ? NotchType.calloutSemibold : NotchType.callout)
                .foregroundStyle(selected ? NotchPalette.textPrimary : NotchPalette.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 2)
            if !preset.isBuiltIn && presets.count > 1 && hovered && !isGenerating {
                NotchIconButton(systemName: "trash", tint: NotchPalette.danger, size: 22, helpText: "删除样式") {
                    deletePreset(id: preset.id)
                }
            }
        }
        .padding(.leading, NotchSpace.xxs)
        .padding(.trailing, NotchSpace.xs)
        .frame(height: 30)
        .background(
            selected ? NotchPalette.surface2 : (hovered ? NotchPalette.hoverOverlay : Color.clear),
            in: shape
        )
        .contentShape(shape)
        .onHover { hoveredPresetID = $0 ? preset.id : (hoveredPresetID == preset.id ? nil : hoveredPresetID) }
        .onTapGesture {
            guard !isGenerating else { return }
            selectedID = preset.id
            statusMessage = nil
            persistPresets()
        }
    }

    private var presetEditorPane: some View {
        let idx = selectedIndex
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: NotchSpace.xxs) {
                Text("样式名称")
                    .font(NotchType.captionMedium)
                    .foregroundStyle(NotchPalette.textSecondary)
                ObsidianAPITextField(
                    placeholder: "例如：周会纪要",
                    text: Binding(
                        get: { presets[idx].name },
                        set: { presets[idx].name = $0 }
                    ),
                    disabled: isGenerating
                )
            }

            VStack(alignment: .leading, spacing: NotchSpace.xxs) {
                HStack(spacing: NotchSpace.xs) {
                    Text("提示词")
                        .font(NotchType.captionMedium)
                        .foregroundStyle(NotchPalette.textSecondary)
                    Spacer()
                    if isBuiltInModified {
                        Button("恢复默认") {
                            restoreSelectedBuiltIn()
                        }
                        .buttonStyle(.plain)
                        .font(NotchType.captionMedium)
                        .foregroundStyle(NotchPalette.warning)
                        .disabled(isGenerating)
                    }
                    Button("保存样式") {
                        persistPresets()
                        statusMessage = (false, "已保存样式「\(selectedPreset.name.isEmpty ? "未命名样式" : selectedPreset.name)」")
                    }
                    .buttonStyle(.plain)
                    .font(NotchType.captionMedium)
                    .foregroundStyle(NotchPalette.textPrimary.opacity(0.86))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(NotchPalette.surface2, in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
                            .strokeBorder(NotchPalette.borderHairline, lineWidth: 0.6)
                    )
                    .disabled(isGenerating)
                }

                ObsidianPromptTextEditor(
                    text: Binding(
                        get: { presets[idx].systemPrompt },
                        set: { presets[idx].systemPrompt = $0 }
                    ),
                    disabled: isGenerating
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(NotchPalette.inset, in: RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
                        .strokeBorder(NotchPalette.borderHairline, lineWidth: 0.75)
                )
            }
        }
        .padding(NotchSpace.sm)
        .obsidianCard(cornerRadius: NotchRadius.m)
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                if isGenerating {
                    ProgressView()
                        .controlSize(.mini)
                    Text("正在按「\(selectedPreset.name)」总结并生成笔记...")
                        .font(NotchType.captionMedium)
                        .foregroundStyle(NotchPalette.accent)
                        .lineLimit(1)
                } else if let status = statusMessage {
                    Image(systemName: status.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(status.isError ? NotchPalette.danger : NotchPalette.success)
                    Text(status.text)
                        .font(NotchType.captionMedium)
                        .foregroundStyle(status.isError ? NotchPalette.danger : NotchPalette.success)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(status.text)
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10.5))
                        .foregroundStyle(NotchPalette.success)
                    Text("模型：\(store.settings.naming.model)")
                        .font(NotchType.caption)
                        .foregroundStyle(NotchPalette.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(height: 18)

            Spacer(minLength: 8)

            Button("取消") {
                persistPresets()
                onClose()
            }
            .buttonStyle(NotchPillButtonStyle(prominent: false))
            .disabled(isGenerating)

            Button(isGenerating ? "生成中..." : "生成并写入笔记") {
                runSummary()
            }
            .buttonStyle(NotchPillButtonStyle(prominent: true))
            .disabled(isGenerating)
        }
    }

    private func addCustomPreset() {
        let count = presets.filter { !$0.isBuiltIn }.count + 1
        let custom = SummaryPromptPreset(
            name: "自定义样式 \(count)",
            summary: "按个人偏好整理录音内容",
            systemPrompt: """
            请将下面这段录音转写整理为中文 Markdown 笔记：
            1. 第一行使用一级标题（# 标题）概括主题；
            2. 按重点分条列出核心信息与后续建议；
            3. 语言精炼、保留关键细节。
            """,
            isBuiltIn: false
        )
        presets.append(custom)
        selectedID = custom.id
        statusMessage = nil
        persistPresets()
    }

    private func deletePreset(id: String) {
        guard presets.count > 1 else { return }
        presets.removeAll { $0.id == id }
        if selectedID == id {
            selectedID = presets[0].id
        }
        statusMessage = nil
        persistPresets()
    }

    private func restoreSelectedBuiltIn() {
        guard let original = builtInOriginal else { return }
        presets[selectedIndex] = original
        persistPresets()
        statusMessage = (false, "已恢复「\(original.name)」默认提示词")
    }

    private func persistPresets() {
        store.saveSummaryPresets(presets, selectedID: selectedID)
    }

    private func runSummary() {
        persistPresets()
        let activePreset = selectedPreset
        isGenerating = true
        statusMessage = nil
        Task {
            let errorText = await store.summarizeRecordingToNote(recordingID: recording.id, preset: activePreset)
            isGenerating = false
            if let errorText {
                statusMessage = (true, errorText)
            }
        }
    }
}
