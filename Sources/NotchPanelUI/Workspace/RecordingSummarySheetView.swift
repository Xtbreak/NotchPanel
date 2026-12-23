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

    private var dialogSurface: Color { Color(red: 0.094, green: 0.102, blue: 0.114) }
    private var sectionSurface: Color { Color(red: 0.122, green: 0.131, blue: 0.145) }
    private var inputSurface: Color { Color(red: 0.067, green: 0.072, blue: 0.082) }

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
            || original.summary != selectedPreset.summary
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
            .frame(height: 256)

            Rectangle()
                .fill(NotchTheme.subtleBorder)
                .frame(height: 0.5)

            footerBar
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(width: 752)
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
                Text("总结录音到笔记")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(NotchTheme.textPrimary)
                Text("来源：\(recording.title) · 共 \(recording.transcript.count) 字")
                    .font(.system(size: 10.5))
                    .foregroundStyle(NotchTheme.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                if !isGenerating {
                    persistPresets()
                    onClose()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(NotchTheme.textSecondary)
                    .frame(width: 24, height: 24)
                    .background(Color.white.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(isGenerating)
            .help("关闭 (Esc)")
        }
    }

    private var presetSidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("总结样式")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(NotchTheme.textPrimary)
                Spacer()
                Button {
                    addCustomPreset()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("新建")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(NotchTheme.quotaNormal)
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
        .background(sectionSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.055), lineWidth: 0.6)
        )
    }

    private func presetRow(_ preset: SummaryPromptPreset) -> some View {
        let selected = preset.id == selectedID
        let hovered = hoveredPresetID == preset.id
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(preset.name.isEmpty ? "未命名样式" : preset.name)
                        .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? NotchTheme.textPrimary : NotchTheme.textSecondary)
                        .lineLimit(1)
                    if !preset.isBuiltIn {
                        Text("自定义")
                            .font(.system(size: 9))
                            .foregroundStyle(NotchTheme.textTertiary)
                    }
                }
                Text(preset.summary.isEmpty ? "自定义总结提示词" : preset.summary)
                    .font(.system(size: 10))
                    .foregroundStyle(NotchTheme.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 2)
            if !preset.isBuiltIn && presets.count > 1 && hovered && !isGenerating {
                Button {
                    deletePreset(id: preset.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10))
                        .foregroundStyle(NotchTheme.criticalCoral.opacity(0.85))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("删除自定义样式")
            }
        }
        .padding(.horizontal, 8.5)
        .padding(.vertical, 6.5)
        .background(
            selected ? NotchTheme.surfaceSelected : (hovered ? Color.white.opacity(0.04) : Color.clear),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.6)
            }
        }
        .contentShape(Rectangle())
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
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3.5) {
                    Text("样式名称")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(NotchTheme.textSecondary)
                    ObsidianAPITextField(
                        placeholder: "例如：周会纪要",
                        text: Binding(
                            get: { presets[idx].name },
                            set: { presets[idx].name = $0 }
                        ),
                        disabled: isGenerating
                    )
                }
                .frame(width: 152)

                VStack(alignment: .leading, spacing: 3.5) {
                    Text("适用场景说明")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(NotchTheme.textSecondary)
                    ObsidianAPITextField(
                        placeholder: "一句话说明这个样式的输出侧重",
                        text: Binding(
                            get: { presets[idx].summary },
                            set: { presets[idx].summary = $0 }
                        ),
                        disabled: isGenerating
                    )
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("提示词内容")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(NotchTheme.textSecondary)
                    Text("可直接修改，生成时自动保存")
                        .font(.system(size: 9.5))
                        .foregroundStyle(NotchTheme.textTertiary)
                    Spacer()
                    if isBuiltInModified {
                        Button("恢复默认") {
                            restoreSelectedBuiltIn()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(NotchTheme.warningAmber)
                        .disabled(isGenerating)
                    }
                    Button("保存样式") {
                        persistPresets()
                        statusMessage = (false, "已保存样式「\(selectedPreset.name.isEmpty ? "未命名样式" : selectedPreset.name)」")
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(NotchTheme.quotaNormal)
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
                .background(inputSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.7)
                )
            }
        }
        .padding(11)
        .background(sectionSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.055), lineWidth: 0.6)
        )
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                if isGenerating {
                    ProgressView()
                        .controlSize(.mini)
                    Text("正在按「\(selectedPreset.name)」总结并生成笔记...")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(NotchTheme.quotaNormal)
                        .lineLimit(1)
                } else if let status = statusMessage {
                    Image(systemName: status.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(status.isError ? NotchTheme.criticalCoral : NotchTheme.contextNormal)
                    Text(status.text)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(status.isError ? NotchTheme.criticalCoral : NotchTheme.contextNormal)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(status.text)
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10))
                        .foregroundStyle(NotchTheme.contextNormal.opacity(0.88))
                    Text("模型 \(store.settings.naming.model) · 生成后自动写入「笔记」并跳转查看")
                        .font(.system(size: 11))
                        .foregroundStyle(NotchTheme.textSecondary)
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
