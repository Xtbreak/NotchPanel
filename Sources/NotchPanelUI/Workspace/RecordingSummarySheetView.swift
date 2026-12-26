import AppKit
import NotchPanelCore
import SwiftUI

/// 录音总结浮层。使用固定页脚反馈生成结果，避免调整提示词时按钮移位。
public struct RecordingSummarySheetView: View {
    @Bindable public var store: AppStore
    public let recording: RecordingItem
    public let onClose: () -> Void
    private let compact: Bool

    @ViewState private var presets: [SummaryPromptPreset]
    @ViewState private var selectedID: String
    @ViewState private var hoveredPresetID: String?
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var statusMessage: (isError: Bool, text: String)?
    private var isGenerating: Bool { store.isGeneratingSummary }

    public init(store: AppStore, recording: RecordingItem, compact: Bool = false, onClose: @escaping () -> Void) {
        self.store = store
        self.recording = recording
        self.compact = compact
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
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            headerBar

            HStack(alignment: .top, spacing: NotchSpace.sm) {
                presetSidebar
                    .frame(width: 184)
                presetEditorPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)

            Rectangle()
                .fill(NotchPalette.separatorColor(for: contrast))
                .frame(height: 0.5)

            footerBar
        }
        .padding(.horizontal, NotchSpace.md)
        .padding(.vertical, compact ? NotchSpace.xs : NotchSpace.sm)
        .frame(maxWidth: 752, maxHeight: 360)
        .notchFloatingSurface(cornerRadius: NotchRadius.l, useMaterial: false)
        .padding(.horizontal, NotchSpace.sm)
        .padding(.vertical, 6)
        .preferredColorScheme(.dark)
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: NotchSpace.xs) {
            NotchMedallion(symbol: "sparkles", size: 28)
            Text("总结录音到笔记")
                .font(NotchType.title)
                .fixedSize()
                .foregroundStyle(NotchPalette.textPrimary)
            Text(recording.title)
                .font(NotchType.calloutRegular)
                .foregroundStyle(NotchPalette.textSecondary)
                .lineLimit(1)
                .help(recording.title)
            Spacer(minLength: 0)
            NotchIconButton(systemName: "xmark", size: 26, helpText: "关闭 (Esc)") {
                if !isGenerating { onClose() }
            }
            .disabled(isGenerating)
        }
    }

    private var presetSidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("总结样式")
                    .font(NotchType.bodySemibold)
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
                }
                .buttonStyle(NotchButtonStyle(role: .ghost, compact: true))
                .disabled(isGenerating)
            }

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(spacing: 4) {
                        ForEach(presets) { preset in
                            presetRow(preset).id(preset.id)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .notchScroll(trailingGutter: NotchSpace.xs)
                .onChange(of: selectedID, initial: true) { _, id in proxy.scrollTo(id) }
            }
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .obsidianCard(cornerRadius: NotchRadius.l)
    }

    private func presetRow(_ preset: SummaryPromptPreset) -> some View {
        let selected = preset.id == selectedID
        let hovered = hoveredPresetID == preset.id
        let name = preset.name.isEmpty ? "未命名样式" : preset.name
        return HStack(spacing: NotchSpace.xxs) {
            Button {
                selectedID = preset.id
                statusMessage = nil
            } label: {
                HStack(spacing: NotchSpace.xs) {
                    NotchMedallion(symbol: symbol(for: preset), isSelected: selected, size: 22)
                    Text(name)
                        .font(selected ? NotchType.calloutSemibold : NotchType.callout)
                        .foregroundStyle(selected ? NotchPalette.textPrimary : NotchPalette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .notchFocusRing(radius: 12)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(preset.summary.isEmpty ? name : name + "\n" + preset.summary)
            .disabled(isGenerating)
            if !preset.isBuiltIn && presets.count > 1 {
                ZStack {
                    if hovered || selected {
                        NotchIconButton(systemName: "trash", tint: NotchPalette.danger, size: 24, helpText: "删除样式") {
                            deletePreset(id: preset.id)
                        }
                        .disabled(isGenerating)
                    }
                }
                .frame(width: 24, height: 24)
            }
        }
        .padding(.horizontal, NotchSpace.xxs)
        .notchSelectionRow(selected: selected, hovered: hovered)
        .onHover { hoveredPresetID = $0 ? preset.id : (hoveredPresetID == preset.id ? nil : hoveredPresetID) }
    }

    private func symbol(for preset: SummaryPromptPreset) -> String {
        switch preset.id {
        case "meeting-minutes": "person.2.fill"
        case "structured-notes": "list.bullet.indent"
        case "action-checklist": "checklist"
        case "executive-brief": "text.alignleft"
        default: "doc.text"
        }
    }

    private var presetEditorPane: some View {
        let activeID = selectedPreset.id
        let nameLayout = compact ? AnyLayout(HStackLayout(spacing: NotchSpace.xs))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: NotchSpace.xxs))
        return VStack(alignment: .leading, spacing: compact ? 4 : 8) {
            nameLayout {
                Text("样式名称")
                    .fixedSize()
                    .font(NotchType.captionMedium)
                    .foregroundStyle(NotchPalette.textSecondary)
                ObsidianAPITextField(
                    placeholder: "例如：周会纪要",
                    text: binding(for: activeID, field: \.name),
                    disabled: isGenerating
                )
                .accessibilityLabel("样式名称")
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
                        .notchFocusRing()
                        .font(NotchType.captionMedium)
                        .foregroundStyle(NotchPalette.warning)
                        .disabled(isGenerating)
                    }
                    Button("保存样式") {
                        persistPresets()
                        statusMessage = (false, "已保存样式「\(selectedPreset.name.isEmpty ? "未命名样式" : selectedPreset.name)」")
                    }
                    .buttonStyle(NotchButtonStyle(role: .secondary, compact: true))
                    .disabled(isGenerating)
                }

                ObsidianPromptTextEditor(
                    text: binding(for: activeID, field: \.systemPrompt),
                    disabled: isGenerating
                )
                .id(activeID)
                .accessibilityLabel("总结提示词")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(NotchPalette.inset, in: RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
                        .strokeBorder(NotchPalette.borderColor(for: contrast), lineWidth: 0.75)
                )
            }
        }
        .padding(NotchSpace.sm)
        .obsidianCard(cornerRadius: NotchRadius.l)
    }

    // 样式变更后旧文本编辑器仍可能回调，仅回写到同一 ID。
    private func binding(for id: String, field: WritableKeyPath<SummaryPromptPreset, String>) -> Binding<String> {
        Binding(
            get: { presets.first(where: { $0.id == id })?[keyPath: field] ?? "" },
            set: { value in
                guard let index = presets.firstIndex(where: { $0.id == id }) else { return }
                presets[index][keyPath: field] = value
                statusMessage = nil
            }
        )
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                if let status = statusMessage {
                    Image(systemName: status.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(status.isError ? NotchPalette.danger : NotchPalette.success)
                    Text(status.text)
                        .font(NotchType.captionMedium)
                        .foregroundStyle(status.isError ? NotchPalette.danger : NotchPalette.success)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(status.text)
                }
            }
            .frame(height: 18)

            Spacer(minLength: 8)

            Button("取消", action: onClose)
                .buttonStyle(NotchButtonStyle(role: .secondary))
                .fixedSize()
                .disabled(isGenerating)

            Button {
                runSummary()
            } label: {
                Text(isGenerating ? "生成中…" : "生成并写入笔记")
                    .lineLimit(1)
                    .frame(width: 88)
            }
            .buttonStyle(NotchButtonStyle(role: .primary))
            .fixedSize()
            .help("使用 \(store.settings.naming.model) 生成笔记")
            .keyboardShortcut(.return, modifiers: .command)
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
    }

    private func deletePreset(id: String) {
        guard presets.count > 1 else { return }
        presets.removeAll { $0.id == id }
        if selectedID == id {
            selectedID = presets[0].id
        }
        statusMessage = nil
    }

    private func restoreSelectedBuiltIn() {
        guard let original = builtInOriginal else { return }
        presets[selectedIndex] = original
        statusMessage = (false, "已恢复「\(original.name)」默认提示词")
    }

    private func persistPresets() {
        store.saveSummaryPresets(presets, selectedID: selectedID)
    }

    private func runSummary() {
        guard !isGenerating else { return }
        persistPresets()
        let activePreset = selectedPreset
        store.isGeneratingSummary = true
        statusMessage = nil
        Task { @MainActor in
            defer { store.isGeneratingSummary = false }
            let errorText = await store.summarizeRecordingToNote(recordingID: recording.id, preset: activePreset)
            if let errorText {
                statusMessage = (true, errorText)
            }
        }
    }
}
