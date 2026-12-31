import SwiftUI

/// 由工作台的有效内容区决定大小。准备、录制和保存共用左侧卡片尺寸。
struct RecordingLayout: Equatable, Sendable {
    let width: CGFloat
    let contentHeight: CGFloat

    var isCompact: Bool { width < 760 || contentHeight < 368 }
    var isSmall: Bool { width < 670 || contentHeight < 326 }
    var topInset: CGFloat { isCompact ? 8 : 12 }
    var padding: CGFloat { isCompact ? 8 : 12 }
    var gap: CGFloat { isCompact ? 6 : 8 }
    var cardHeight: CGFloat { isCompact ? 48 : 58 }
    var discSize: CGFloat { isCompact ? 28 : 32 }
    var playerHeight: CGFloat { isCompact ? 40 : 44 }
    var waveHeight: CGFloat { isCompact ? 22 : 26 }
    var headerHeight: CGFloat { isCompact ? 36 : 40 }
    var sidebarWidth: CGFloat { min(244, max(204, (width * 0.33).rounded())) }
}

private struct RecordingLayoutKey: EnvironmentKey {
    static let defaultValue = RecordingLayout(width: 840, contentHeight: 428)
}

extension EnvironmentValues {
    var recordingLayout: RecordingLayout {
        get { self[RecordingLayoutKey.self] }
        set { self[RecordingLayoutKey.self] = newValue }
    }
}
