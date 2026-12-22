import AppKit
import ApplicationServices
import AVFoundation
import Foundation

public enum PermissionGrantState: Equatable, Sendable {
    case granted
    case notDetermined
    case denied
}

/// 统一处理辅助功能、麦克风与系统音频权限检测及系统设置直达跳转。
@MainActor
public enum SystemPermissionHelper {
    private static let accessibilityURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )!
    private static let inputMonitoringURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
    )!
    private static let microphoneURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
    )!
    private static let systemAudioURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
    )!

    public static var isAccessibilityGranted: Bool {
        AXIsProcessTrusted()
    }

    public static var isInputMonitoringGranted: Bool {
        CGPreflightListenEventAccess()
    }

    public static var microphoneState: PermissionGrantState {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return .granted
        case .notDetermined:
            return .notDetermined
        case .denied, .restricted:
            return .denied
        @unknown default:
            return .denied
        }
    }

    /// 触发系统注册入口并直接打开「隐私与安全性 -> 辅助功能」，解决菜单栏应用不弹系统设置的问题。
    public static func openAccessibilitySettings() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        openSystemSettings(accessibilityURL)
    }

    public static func openInputMonitoringSettings() {
        openSystemSettings(inputMonitoringURL)
    }

    public static func openMicrophoneSettings() {
        openSystemSettings(microphoneURL)
    }

    public static func openSystemAudioSettings() {
        openSystemSettings(systemAudioURL)
    }

    /// 首次请求时弹出原生麦克风授权框；若曾拒绝则直接跳转系统设置。
    @discardableResult
    public static func requestOrOpenMicrophonePermission() async -> Bool {
        switch microphoneState {
        case .granted:
            return true
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            if !granted {
                openMicrophoneSettings()
            }
            return granted
        case .denied:
            openMicrophoneSettings()
            return false
        }
    }

    private static func openSystemSettings(_ url: URL) {
        NSWorkspace.shared.open(url)
    }
}
