import NotchPanelCore
import SwiftUI

/// 两页只替换状态、主操作和菜单内容。编辑标题时正文和播放器保持原位。
struct ReadingCardHeader<Status: View, Action: View, Items: View>: View {
    let store: AppStore
    let scope: ContentCategoryScope
    let itemID: UUID
    let title: String
    let date: Date
    let groupName: String
    @Binding var renamingID: UUID?
    @ViewBuilder let status: Status
    @ViewBuilder let primary: Action
    @ViewBuilder let items: Items

    @Environment(\.recordingLayout) private var layout
    @ViewState private var titleHovered = false
    @ViewState private var menuHovered = false

    private var kind: String { scope == .note ? "笔记" : "录音" }
    private var displayTitle: String { title.isEmpty ? "未命名\(kind)" : title }

    var body: some View {
        HStack(alignment: .top, spacing: NotchSpace.xs) {
            VStack(alignment: .leading, spacing: NotchSpace.xxs) {
                titleRow.frame(height: 20)
                HStack(spacing: 6) {
                    Text(NotchFormatters.shortRelativeDate(date))
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.textTertiary)
                    status
                }
                .font(NotchType.caption)
                .lineLimit(1)
                .foregroundStyle(NotchPalette.textSecondary)
                .padding(.leading, NotchSpace.xxs)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                CategoryPickerButton(store: store, scope: scope, currentGroupName: groupName) { chosen in
                    switch scope {
                    case .note: store.assignNoteCategory(id: itemID, category: chosen)
                    case .recording: store.assignRecordingCategory(id: itemID, category: chosen)
                    }
                }
                primary
                moreMenu
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .frame(height: layout.headerHeight)
        .padding(.horizontal, layout.isCompact ? NotchSpace.sm : NotchSpace.md)
        .padding(.top, layout.topInset)
        .padding(.bottom, layout.isCompact ? 6 : 10)
    }

    @ViewBuilder
    private var titleRow: some View {
        if renamingID == itemID {
            CardTitleField(title: title, label: "\(kind)标题") { change in
                if let change {
                    switch scope {
                    case .note: store.updateNoteTitle(id: itemID, title: change)
                    case .recording: store.renameRecording(id: itemID, title: change)
                    }
                }
                if renamingID == itemID { renamingID = nil }
            }
            .id(itemID)
        } else {
            Button {
                titleHovered = false
                renamingID = itemID
            } label: {
                HStack(spacing: 6) {
                    Text(verbatim: displayTitle)
                        .font(NotchType.title)
                        .minimumScaleFactor(0.89)
                        .foregroundStyle(NotchPalette.textPrimary)
                        .lineLimit(1)
                    Image(systemName: "pencil")
                        .font(NotchType.captionMedium)
                        .foregroundStyle(NotchPalette.textTertiary)
                        .opacity(titleHovered ? 1 : 0)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, NotchSpace.xxs)
                .frame(height: 20)
                .background(titleHovered ? NotchPalette.hoverOverlay : .clear,
                            in: RoundedRectangle(cornerRadius: NotchRadius.xs))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .notchFocusRing()
            .onHover { titleHovered = $0 }
            .notchHelp(displayTitle + " · 点击修改标题")
            .accessibilityHint("修改\(kind)标题")
        }
    }

    private var moreMenu: some View {
        let busy = scope == .note && store.noteNamingTasks[itemID] != nil
        let failed = scope == .note && store.noteFiles?.failed.contains(itemID) == true
        return Menu {
            items
        } label: {
            Group {
                if busy {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "ellipsis").font(NotchType.headline)
                }
            }
            .foregroundStyle(failed ? NotchPalette.warning : NotchPalette.textSecondary)
            .frame(width: NotchTheme.controlHeight, height: NotchTheme.controlHeight)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: NotchTheme.controlHeight, height: NotchTheme.controlHeight)
        .background(menuHovered ? NotchPalette.hoverOverlay : .clear, in: RoundedRectangle(cornerRadius: NotchRadius.s))
        .onHover { menuHovered = $0 }
        .notchHelp(failed ? "笔记文件写入失败 · 更多操作" : "更多操作")
        .accessibilityLabel("更多\(kind)操作")
    }
}

struct ReadingCardAction: View {
    let symbol: String
    let title: String
    var running = false
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                NotchSymbol(name: symbol, color: enabled || running ? NotchPalette.accent : NotchPalette.textDisabled)
                    .frame(width: 12)
                    .accessibilityHidden(true)
                Group {
                    if running { Text(title).foregroundStyle(NotchPalette.textPrimary) }
                    else { Text(title) }
                }
                .lineLimit(1)
                .frame(minWidth: 58)
            }
        }
        .buttonStyle(NotchButtonStyle(role: .primary))
        .fixedSize()
        .disabled(!enabled)
    }
}

private struct CardTitleField: View {
    let title: String
    let label: String
    let finish: (String?) -> Void
    @ViewState private var draft: String
    @ViewState private var finished = false
    @FocusState private var focused: Bool

    init(title: String, label: String, finish: @escaping (String?) -> Void) {
        self.title = title
        self.label = label
        self.finish = finish
        _draft = ViewState(initialValue: title)
    }

    var body: some View {
        TextField(label, text: $draft)
            .textFieldStyle(.plain)
            .focused($focused)
            .font(NotchType.title)
            .lineLimit(1)
            .padding(.horizontal, NotchSpace.xxs)
            .frame(maxWidth: .infinity, minHeight: 20)
            .foregroundStyle(NotchPalette.textPrimary)
            .background(NotchPalette.surface2, in: RoundedRectangle(cornerRadius: NotchRadius.xs))
            .overlay {
                RoundedRectangle(cornerRadius: NotchRadius.xs)
                    .strokeBorder(NotchPalette.accent.opacity(0.65))
                    .allowsHitTesting(false)
            }
            .accessibilityLabel(label)
            .iBeamCursor()
            .onSubmit { end() }
            .onExitCommand { end(cancel: true) }
            .onChange(of: focused) { _, active in if !active { end() } }
            .onAppear { focused = true }
            .onDisappear { end() }
    }

    private func end(cancel: Bool = false) {
        guard !finished else { return }
        finished = true
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        finish(!cancel && !value.isEmpty && draft != title && value != title ? value : nil)
    }
}
