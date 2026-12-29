import SwiftUI

/// 仅在新建或重命名时占用工具栏，正文及其撤销栈始终保持挂载。
struct NoteRenameControl: View {
    let title: String
    let finish: (String?) -> Void
    @ViewState private var draft: String
    @ViewState private var finished = false
    @FocusState private var focused: Bool

    init(title: String, finish: @escaping (String?) -> Void) {
        self.title = title
        self.finish = finish
        _draft = ViewState(initialValue: title)
    }

    var body: some View {
        HStack(spacing: NotchSpace.xs) {
            TextField("笔记标题", text: $draft)
                .textFieldStyle(.plain)
                .focused($focused)
                .font(NotchType.bodySemibold)
                .lineLimit(1)
                .padding(.horizontal, NotchSpace.xs)
                .frame(maxWidth: .infinity, minHeight: NotchTheme.controlHeight)
                .foregroundStyle(NotchPalette.textPrimary)
                .background(NotchPalette.surface1, in: RoundedRectangle(cornerRadius: NotchRadius.s))
                .overlay {
                    RoundedRectangle(cornerRadius: NotchRadius.s)
                        .strokeBorder(focused ? NotchPalette.accent : NotchPalette.borderStrong)
                        .allowsHitTesting(false)
                }
                .accessibilityLabel("笔记标题")
                .iBeamCursor()
                .onSubmit { end() }
                .onExitCommand { end(cancel: true) }
                .onChange(of: focused) { _, active in if !active { end() } }
                .onAppear { focused = true }

            NotchIconButton(systemName: "checkmark", tint: NotchPalette.accent, helpText: "完成重命名") { end() }
                .accessibilityLabel("完成重命名")
        }
        .onDisappear { end() }
    }

    private func end(cancel: Bool = false) {
        guard !finished else { return }
        finished = true
        let change = !cancel && draft != title && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        finish(change ? draft : nil)
    }
}
