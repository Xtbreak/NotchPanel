import AppKit
import SwiftUI

struct TodoInboxSettingsRow: View {
    var notifications = NotificationCenter.default
    let openFolder: () -> Void
    private static let purpose = "批量添加待办，不用逐条输入"
    private static let example = "例如，把 AI 生成的会后待办 JSON 文件放到这里。"
    private static let result = "NotchPanel 每 2 秒检查一次，自动导入并去重。"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovering = false
    @ViewState private var showingHint = false

    var body: some View {
        SettingsFormRow(
            "待办收件箱",
            hint: [Self.purpose, Self.example, Self.result].joined(separator: "\n"),
            showsRowHelp: false
        ) {
            Button("打开收件箱") {
                dismiss()
                openFolder()
            }
            .buttonStyle(NotchButtonStyle(role: .secondary))
            .accessibilityHint("在访达中打开用于批量导入待办的文件夹")
        }
        .background {
            InboxHoverArea { inside in
                if inside { hovering = true } else { dismiss() }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .task(id: hovering) {
            guard hovering else { return }
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard hovering, !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : NotchMotion.fast) { showingHint = true }
        }
        .overlay {
            if showingHint {
                GeometryReader { row in
                    hint.offset(x: -NotchSpace.sm, y: row.size.height + NotchSpace.xxs)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.opacity)
            }
        }
        .onReceive(notifications.publisher(for: .notchClosePopovers)) { _ in dismiss() }
        .onDisappear(perform: dismiss)
    }

    private var hint: some View {
        VStack(alignment: .leading, spacing: NotchSpace.xxs) {
            Text(Self.purpose)
                .font(NotchType.bodySemibold)
                .foregroundStyle(NotchPalette.textPrimary)
            Text(Self.example)
            Text(Self.result)
        }
        .font(NotchType.calloutRegular)
        .foregroundStyle(NotchPalette.textSecondary)
        .frame(maxWidth: 294, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, NotchSpace.sm)
        .padding(.vertical, NotchSpace.xs)
        .notchFloatingSurface(cornerRadius: NotchRadius.s, useMaterial: false)
    }

    private func dismiss() {
        hovering = false
        showingHint = false
    }
}

/// 工作台不会激活应用。复用额度环的 activeAlways 热区，整行只跟踪一次进出。
private struct InboxHoverArea: NSViewRepresentable {
    let onHover: (Bool) -> Void

    func makeNSView(context: Context) -> NotchHoverTrackingView {
        let tracker = NotchHoverTrackingView(frame: .zero)
        tracker.clipsToBounds = true
        tracker.updateTrackingAreas()
        return tracker
    }

    func updateNSView(_ view: NotchHoverTrackingView, context: Context) {
        view.onHoverChange = onHover
    }
}
