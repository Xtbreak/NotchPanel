import SwiftUI

/// 同一说话人可能出现多次。行号只定位输入框，保存时始终用录音和说话人编号。
struct RecordingSpeakerTarget: Hashable {
    let recordingID: UUID
    let speakerID: String
    let row: Int
}

struct RecordingSpeakerLabel: View {
    static func width(in layout: RecordingLayout) -> CGFloat { layout.isCompact ? 60 : 72 }

    let target: RecordingSpeakerTarget
    private let store: AppStore
    @Binding private var editing: RecordingSpeakerTarget?
    @ViewState private var draft = ""
    @ViewState private var hovered = false
    @FocusState private var focused: Bool
    @Environment(\.recordingLayout) private var layout
    @Environment(\.colorSchemeContrast) private var contrast

    init?(store: AppStore, recordingID: UUID?, speakerID: String?, row: Int, editing: Binding<RecordingSpeakerTarget?>) {
        guard let recordingID, let speakerID, !speakerID.isEmpty else { return nil }
        self.store = store
        target = RecordingSpeakerTarget(recordingID: recordingID, speakerID: speakerID, row: row)
        _editing = editing
    }

    var body: some View {
        let name = store.speakerName(recordingID: target.recordingID, speakerID: target.speakerID)
        let shape = RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
        Group {
            if editing == target {
                TextField("说话人", text: $draft)
                    .textFieldStyle(.plain)
                    .foregroundStyle(NotchPalette.textPrimary)
                    .padding(.horizontal, NotchSpace.xxs)
                    .frame(height: 20)
                    .background(NotchPalette.inset, in: shape)
                    .overlay(shape.strokeBorder(NotchPalette.focusColor(for: contrast)).allowsHitTesting(false))
                    .iBeamCursor()
                    .accessibilityLabel("说话人名称")
                    .accessibilityHint("回车应用到整条录音，清空后回车恢复编号，按退出键取消")
                    .focused($focused)
                    .onAppear { focused = true }
                    .onExitCommand { cancel() }
                    .onSubmit {
                        guard editing == target else { return }
                        if draft == name || store.renameSpeaker(recordingID: target.recordingID, speakerID: target.speakerID, name: draft) {
                            cancel()
                        }
                    }
                    .onChange(of: focused) { _, focused in if !focused { cancel() } }
                    .onChange(of: store.isWorkspaceExpanded) { _, expanded in if !expanded { cancel() } }
                    .onDisappear { cancel() }
            } else {
                Button {
                    draft = name
                    editing = target
                } label: {
                    Text(verbatim: name)
                        .truncationMode(.tail)
                        .foregroundStyle(hovered ? NotchPalette.actionText : NotchPalette.textSecondary)
                        .padding(.horizontal, NotchSpace.xxs)
                        .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                        .background(hovered ? NotchPalette.selectedTint : NotchPalette.hoverOverlay, in: shape)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .notchFocusRing(radius: NotchRadius.xs)
                .accessibilityLabel(Text(verbatim: "修改说话人名称，\(name)"))
                .accessibilityHint("应用到这条录音中该说话人的全部发言")
            }
        }
        .font(NotchType.captionMedium)
        .lineLimit(1)
        .frame(width: Self.width(in: layout))
        .onHover { hovered = $0 }
    }

    private func cancel() {
        guard editing == target else { return }
        editing = nil
        focused = false
    }
}
