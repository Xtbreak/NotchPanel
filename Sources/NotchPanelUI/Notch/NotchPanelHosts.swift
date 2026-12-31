import AppKit
import NotchPanelCore
import SwiftUI

struct NotchBarContainerView: View {
    let store: AppStore
    let geometry: NotchGeometrySnapshot
    let onTap: (WorkspaceTab?) -> Void
    let onHoverChange: (Bool) -> Void

    var body: some View {
        NotchBarView(
            geometry: geometry,
            isRecording: store.isRecording,
            isRecordingPaused: store.isRecordingPaused,
            isAIMonitorEnabled: store.settings.agentMonitor.enabled,
            barSlots: store.quotaBarSlots,
            completionEvent: store.lastCompletedAgent,
            onTap: { onTap(store.settings.notchClicks.left ?? store.settings.defaultTab) },
            onHoverChange: onHoverChange
        )
        .accessibilityActions {
            if let right = store.settings.notchClicks.right {
                Button("右键打开\(right.title)") { onTap(right) }
            }
        }
        .contextMenu {
            Button(store.isWorkspaceExpanded ? "收起工作台" : "展开工作台") {
                onTap(nil)
            }
            Button(store.isRecording ? "停止录音" : "开始录音 (\(store.recordingSourceMode.shortBadge))") {
                Task { await store.toggleRecording() }
            }
            if store.services.isMockMode {
                Divider()
                Button("打开前端调试面板") {
                    store.expandWorkspace()
                    store.isPreviewDrawerOpen = true
                }
            }
            Divider()
            Button("退出 NotchPanel") {
                NSApplication.shared.terminate(nil)
            }
        }
    }
}

struct HoverPopoverHostView: View {
    let store: AppStore
    var geometry: NotchGeometrySnapshot
    let onOpen: () -> Void

    var body: some View {
        NotchHoverPopoverView(
            snapshot: store.agentSnapshot,
            geometry: geometry,
            barSlots: store.quotaBarSlots,
            isAIMonitorEnabled: store.settings.agentMonitor.enabled,
            isRecording: store.isRecording,
            isRecordingPaused: store.isRecordingPaused,
            recordingSourceMode: store.recordingSourceMode,
            recordingElapsed: store.recordingElapsed,
            refreshingSources: store.refreshingQuotaSources,
            onRefreshQuota: { source in
                Task { await store.refreshQuota(for: source) }
            },
            onOpenWorkspace: onOpen
        )
    }
}

extension NSHostingView where Content == HoverPopoverHostView {
    convenience init(hoverContent: HoverPopoverHostView) {
        self.init(rootView: hoverContent)
        // 禁用全部 sizingOptions 会令 fittingSize 为零，保留固有尺寸用于换屏重排。
        sizingOptions = [.intrinsicContentSize]
    }

    /// 换屏时先按新宽度重排，再量高度，避免使用上一块屏幕的换行结果。
    func hoverFrame(on geometry: NotchGeometrySnapshot, alignedTo bar: CGRect? = nil) -> CGRect {
        if rootView.geometry != geometry { rootView.geometry = geometry }
        layoutSubtreeIfNeeded()
        return geometry.hoverPopoverFrame(height: ceil(fittingSize.height), alignedTo: bar)
    }
}

struct ReminderToastHostView: View {
    let store: AppStore
    // 退出淡化时继续显示最后一帧，避免状态清空先把内容收成 1pt。
    let event: TodoReminderEvent?
    var inline = false

    var body: some View {
        if let event {
            TodoReminderToastView(
                event: event,
                onComplete: { if store.activeReminder?.id == event.id { store.completeActiveReminder() } },
                onSnooze: { if store.activeReminder?.id == event.id { store.snoozeActiveReminder(minutes: 10) } },
                onDismiss: { if store.activeReminder?.id == event.id { store.dismissActiveReminder() } },
                inline: inline
            )
        } else {
            Color.clear.frame(width: 1, height: 1)
        }
    }
}
