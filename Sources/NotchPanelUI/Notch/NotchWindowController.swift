import AppKit
import NotchPanelCore
import SwiftUI

/// 无焦点悬浮面板基类：点击不抢占前台应用焦点，允许键盘输入时由子类按需开启，并补齐非激活窗内的标准编辑快捷键。
final class NonActivatingPanel: NSPanel {
    var allowsKeyWindow: Bool = false

    override var canBecomeKey: Bool { allowsKeyWindow }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleStandardEditingKeyEquivalent(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private func handleStandardEditingKeyEquivalent(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown,
              let chars = event.charactersIgnoringModifiers?.lowercased() else {
            return false
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let selector: Selector?
        if flags == .command {
            switch chars {
            case "v": selector = #selector(NSText.paste(_:))
            case "c": selector = #selector(NSText.copy(_:))
            case "x": selector = #selector(NSText.cut(_:))
            case "a": selector = #selector(NSText.selectAll(_:))
            case "z": selector = Selector(("undo:"))
            default: selector = nil
            }
        } else if flags == [.command, .shift], chars == "z" {
            selector = Selector(("redo:"))
        } else {
            selector = nil
        }

        guard let selector else { return false }
        if let responder = firstResponder, responder.tryToPerform(selector, with: self) {
            return true
        }
        return NSApp.sendAction(selector, to: nil, from: self)
    }
}

/// 负责常驻刘海条、悬停状态气泡、待办提醒浮窗三个无焦点 AppKit 窗口。
/// 铁律：常驻刘海窗口坐标锁定为 geometry.collapsedBarFrame，任何状态切换零位移。
@MainActor
public final class NotchWindowController {
    private let store: AppStore
    private var geometry: NotchGeometrySnapshot
    private var notchPanel: NonActivatingPanel?
    private var hoverPanel: NonActivatingPanel?
    private var reminderPanel: NonActivatingPanel?
    private var screenObserver: NSObjectProtocol?
    private var observationTask: Task<Void, Never>?

    public var onToggleWorkspace: (() -> Void)?

    public init(store: AppStore) {
        self.store = store
        self.geometry = NotchGeometrySnapshot.forScreen()
    }

    public func start() {
        setupNotchPanel()
        setupHoverPanel()
        setupReminderPanel()
        observeScreenChanges()
        startStateSync()
    }

    public func stop() {
        observationTask?.cancel()
        if let obs = screenObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        notchPanel?.orderOut(nil)
        hoverPanel?.orderOut(nil)
        reminderPanel?.orderOut(nil)
    }

    public var currentGeometry: NotchGeometrySnapshot { geometry }

    private func setupNotchPanel() {
        let frame = geometry.collapsedBarFrame
        let panel = NonActivatingPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.allowsKeyWindow = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false

        let host = NSHostingView(rootView: NotchBarContainerView(store: store, geometry: geometry) { [weak self] in
            self?.onToggleWorkspace?()
        })
        host.frame = CGRect(origin: .zero, size: frame.size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        notchPanel = panel
    }

    private func setupHoverPanel() {
        let frame = geometry.belowNotchFloatingFrame(width: 318, height: 150)
        let panel = NonActivatingPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.allowsKeyWindow = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false

        let host = NSHostingView(rootView: HoverPopoverHostView(store: store) { [weak self] in
            self?.onToggleWorkspace?()
        })
        panel.contentView = host
        hoverPanel = panel
    }

    private func setupReminderPanel() {
        let frame = geometry.belowNotchFloatingFrame(width: 360, height: 74)
        let panel = NonActivatingPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.allowsKeyWindow = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false

        let host = NSHostingView(rootView: ReminderToastHostView(store: store))
        panel.contentView = host
        reminderPanel = panel
    }

    private func observeScreenChanges() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.repositionForCurrentScreen()
            }
        }
    }

    public func repositionForCurrentScreen() {
        geometry = NotchGeometrySnapshot.forScreen()
        if let panel = notchPanel {
            let frame = geometry.collapsedBarFrame
            panel.setFrame(frame, display: true)
            if let host = panel.contentView as? NSHostingView<NotchBarContainerView> {
                host.rootView = NotchBarContainerView(store: store, geometry: geometry) { [weak self] in
                    self?.onToggleWorkspace?()
                }
            }
        }
        syncFloatingPanels()
    }

    private func startStateSync() {
        observationTask?.cancel()
        observationTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                self.syncFloatingPanels()
                await withCheckedContinuation { continuation in
                    withObservationTracking {
                        _ = self.store.isHoverPopoverVisible
                        _ = self.store.activeReminder
                        _ = self.store.agentSnapshot
                        _ = self.store.settings.agentMonitor
                        _ = self.store.isRecording
                    } onChange: {
                        continuation.resume()
                    }
                }
            }
        }
    }

    private func syncFloatingPanels() {
        if let panel = reminderPanel {
            if store.activeReminder != nil {
                let targetSize = panel.contentView?.fittingSize ?? CGSize(width: 360, height: 74)
                let frame = geometry.belowNotchFloatingFrame(
                    width: max(360, targetSize.width),
                    height: max(68, targetSize.height)
                )
                panel.setFrame(frame, display: true)
                panel.orderFrontRegardless()
            } else {
                panel.orderOut(nil)
            }
        }

        if let panel = hoverPanel {
            if store.isHoverPopoverVisible && store.activeReminder == nil && !store.isWorkspaceExpanded {
                let targetSize = panel.contentView?.fittingSize ?? CGSize(width: 318, height: 140)
                let frame = geometry.belowNotchFloatingFrame(
                    width: 318,
                    height: max(56, min(320, targetSize.height))
                )
                panel.setFrame(frame, display: true)
                panel.orderFrontRegardless()
            } else {
                panel.orderOut(nil)
            }
        }
    }
}

private struct NotchBarContainerView: View {
    let store: AppStore
    let geometry: NotchGeometrySnapshot
    let onTap: () -> Void

    var body: some View {
        NotchBarView(
            geometry: geometry,
            isRecording: store.isRecording,
            isRecordingPaused: store.isRecordingPaused,
            isAIMonitorEnabled: store.settings.agentMonitor.enabled,
            barSlots: store.quotaBarSlots,
            completionEvent: store.lastCompletedAgent,
            onTap: onTap,
            onHoverChange: { hovering in
                store.handleNotchHover(hovering)
            }
        )
        .contextMenu {
            Button(store.isWorkspaceExpanded ? "收起工作台" : "展开工作台") {
                onTap()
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

private struct HoverPopoverHostView: View {
    let store: AppStore
    let onOpen: () -> Void

    var body: some View {
        NotchHoverPopoverView(
            snapshot: store.agentSnapshot,
            barSlots: store.quotaBarSlots,
            isAIMonitorEnabled: store.settings.agentMonitor.enabled,
            isRecording: store.isRecording,
            recordingSourceMode: store.recordingSourceMode,
            recordingElapsed: store.recordingElapsed,
            onOpenWorkspace: onOpen
        )
    }
}

private struct ReminderToastHostView: View {
    let store: AppStore

    var body: some View {
        if let event = store.activeReminder {
            TodoReminderToastView(
                event: event,
                onComplete: { store.completeActiveReminder() },
                onSnooze: { store.snoozeActiveReminder(minutes: 10) },
                onDismiss: { store.dismissActiveReminder() }
            )
        } else {
            Color.clear.frame(width: 1, height: 1)
        }
    }
}
