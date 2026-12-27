import SwiftUI

/// 由工作台的有效内容区决定大小。准备、录制、保存和回放共用尺寸。
struct RecordingLayout: Equatable, Sendable {
    let width: CGFloat
    let contentHeight: CGFloat

    var isCompact: Bool { width < 760 || contentHeight < 368 }
    var isSmall: Bool { width < 670 || contentHeight < 326 }
    var topInset: CGFloat { isSmall ? 3 : isCompact ? 7 : 15 }
    var padding: CGFloat { isSmall ? 12 : isCompact ? 14 : 22 }
    var gap: CGFloat { isSmall ? 7 : isCompact ? 9 : 13 }
    var cardHeight: CGFloat { isCompact ? 47 : 60 }
    var discSize: CGFloat { isCompact ? 29 : 37 }
    var playerHeight: CGFloat { isSmall ? 82 : isCompact ? 92 : 114 }
    var waveHeight: CGFloat { isSmall ? 31 : isCompact ? 37 : 48 }
    var transportSpacing: CGFloat { isSmall ? 4 : isCompact ? 5 : 6 }
    var transportControlsHeight: CGFloat { isCompact ? 34 : 41 }
    var headerHeight: CGFloat { isSmall ? 39 : isCompact ? 41 : 46 }

    var sidebarWidth: CGFloat {
        let fraction: CGFloat = isSmall ? 0.31 : isCompact ? 0.305 : 0.295
        return ((width - padding * 2) * fraction + padding * 2).rounded()
    }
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
