import AppKit
import NotchPanelCore
import QuartzCore
import SwiftUI

/// 墨岩设计体系色彩 Token：单深色体系，通过明度阶梯与描边分层，唯一交互信号色为 Signal Blue。
public enum NotchPalette {
    // MARK: - 表面层级
    /// 面板主底 #0E0F11
    public static let canvas = Color(red: 0.055, green: 0.059, blue: 0.067)
    /// 凹槽输入框底 #0B0C0E
    public static let inset = Color(red: 0.043, green: 0.047, blue: 0.055)
    /// 卡片、分组与控件默认表面 #16171A
    public static let surface1 = Color(red: 0.086, green: 0.090, blue: 0.102)
    /// 选中行、分段滑块表面 #1D1F23
    public static let surface2 = Color(red: 0.114, green: 0.122, blue: 0.137)
    /// 浮层：下拉菜单、悬停弹层、弹窗与 Toast #232529
    public static let surface3 = Color(red: 0.137, green: 0.145, blue: 0.161)

    // MARK: - 交互状态叠层与边框
    public static let hoverOverlay = Color.white.opacity(0.075)
    public static let pressedOverlay = Color.white.opacity(0.12)
    public static let selectedTint = accent.opacity(0.14)
    public static let selectedTintHover = accent.opacity(0.20)
    public static let selectedTintPressed = accent.opacity(0.26)

    public static let borderHairline = Color.white.opacity(0.105)
    public static let borderStrong = Color.white.opacity(0.20)
    public static let borderContrast = Color.white.opacity(0.22)
    public static let separator = Color.white.opacity(0.09)
    public static let focusRing = accent

    // MARK: - 文字对比层级
    /// 主文字 #EDEEF0
    public static let textPrimary = Color(red: 0.929, green: 0.933, blue: 0.941)
    /// 次要文字 #BDC3CE
    public static let textSecondary = Color(red: 0.741, green: 0.765, blue: 0.808)
    /// 弱化元信息 #A1A7B2
    public static let textTertiary = Color(red: 0.631, green: 0.655, blue: 0.698)
    /// 禁用态与已完成划掉文字 #949AA4（保持弱化层级且清晰可读）
    public static let textDisabled = Color(red: 0.580, green: 0.604, blue: 0.643)

    // MARK: - 单一信号色与语义色
    /// Signal Blue #61B3FF：选中、焦点、开关、主按钮
    public static let accent = Color(red: 0.38, green: 0.70, blue: 1.0)
    public static let actionText = Color(red: 0.625, green: 0.827, blue: 1)
    public static let destructiveText = Color(red: 1, green: 0.71, blue: 0.74)
    /// 录音红 #FF453A：仅用于录音状态与录音主按钮
    public static let recording = Color(red: 1.0, green: 0.271, blue: 0.227)
    /// 录音刘海指示琥珀 #FFC43D
    public static let recordingAmber = Color(red: 1.0, green: 0.769, blue: 0.239)
    /// 成功绿 #34C77B：已连接、已完成、额度充足
    public static let success = Color(red: 0.204, green: 0.780, blue: 0.482)
    /// 警告黄 #F5B53D：等待、额度一般、临近截止
    public static let warning = Color(red: 0.961, green: 0.710, blue: 0.239)
    /// 危险红 #FF828C：删除、错误、逾期、额度不足
    public static let danger = Color(red: 1, green: 0.51, blue: 0.55)
    /// Claude 标识紫 #B88FF5
    public static let claudeLavender = Color(red: 0.722, green: 0.561, blue: 0.961)
    /// 完成脉冲冰蓝 #BDF0FF
    public static let completionPulse = Color(red: 0.741, green: 0.941, blue: 1.0)

    // MARK: - 额度四档剩余色（严格与业务语义一致）
    public static let quotaFull = accent
    public static let quotaSufficient = success
    public static let quotaModerate = warning
    public static let quotaLow = danger

    public static func borderColor(for contrast: ColorSchemeContrast, strong: Bool = false) -> Color {
        if contrast == .increased {
            return strong ? Color.white.opacity(0.30) : borderContrast
        }
        return strong ? borderStrong : borderHairline
    }

    public static func separatorColor(for contrast: ColorSchemeContrast) -> Color {
        contrast == .increased ? Color.white.opacity(0.14) : separator
    }
}

/// 紧凑工作台按阅读任务分级。调小图形或字号时保留控件的命中区域。
public enum NotchType {
    /// 独立统计数字与页面层级
    public static let display = Font.system(size: 18, weight: .semibold, design: .monospaced)
    public static let title = Font.system(size: 14, weight: .semibold)
    public static let headline = Font.system(size: 13, weight: .semibold)

    /// 转写、长文预览和原生编辑器共用同一套正文度量。
    static let readingSize: CGFloat = 12.5
    static var readingFont: NSFont { .systemFont(ofSize: readingSize) }
    static let reading = Font.system(size: readingSize)
    static let readingSpacing: CGFloat = 4

    /// 单行列表、输入与控件共用 12pt，切入编辑时不改变字面大小。
    public static let body = Font.system(size: 12)
    public static let bodyMedium = Font.system(size: 12, weight: .medium)
    public static let bodySemibold = Font.system(size: 12, weight: .semibold)
    public static let calloutRegular = body
    public static let callout = bodyMedium
    public static let calloutSemibold = bodySemibold
    public static let calloutMono = Font.system(size: 12, weight: .semibold, design: .monospaced)

    /// 时间、日期、计数等辅助信息
    public static let caption = Font.system(size: 11)
    public static let captionMedium = Font.system(size: 11, weight: .medium)
    public static let captionSemibold = Font.system(size: 11, weight: .semibold)
    public static let captionMono = Font.system(size: 11, weight: .medium, design: .monospaced)
}

/// 严格 4 级圆角 + 外框同心圆角
public enum NotchRadius {
    public static let xs: CGFloat = 5
    public static let s: CGFloat = 8
    public static let pill: CGFloat = 14
    public static let m: CGFloat = 14
    public static let l: CGFloat = 18
    public static let panel: CGFloat = 22
}

/// 4pt 空间网格
public enum NotchSpace {
    public static let xxs: CGFloat = 4
    public static let xs: CGFloat = 8
    public static let sm: CGFloat = 12
    public static let md: CGFloat = 16
    public static let lg: CGFloat = 20
    public static let xl: CGFloat = 24
}

/// 严格 3 档动效体系，统一响应系统「减少动态效果」偏好
public enum NotchMotion {
    public static let pressDuration: Double = 0.09
    public static let press = Animation.easeOut(duration: pressDuration)
    public static func expoOut(duration: Double) -> Animation {
        .timingCurve(0.16, 1, 0.3, 1, duration: duration)
    }

    public static var islandMorphCurve: CAMediaTimingFunction { .init(controlPoints: 0.21, 0.60, 0.24, 1) }
    public static var expoOutCurve: CAMediaTimingFunction { .init(controlPoints: 0.16, 1, 0.3, 1) }
    public static var softCollapseCurve: CAMediaTimingFunction { .init(controlPoints: 0.36, 0, 0.27, 1) }

    public static let shellExpandDuration: Double = 0.27
    public static let shellCollapseDuration: Double = 0.21
    public static let contentInDelay: Double = 0.05
    public static let contentInDuration: Double = 0.16
    public static let contentOutDuration: Double = 0.11
    public static let popoverExpandDuration: Double = 0.20
    public static let popoverCollapseDuration: Double = 0.16
    public static let popoverContentInDelay: Double = 0.04

    public static let iconPressScale: CGFloat = 0.94
    public static let tabPressScale: CGFloat = 0.98
    public static let buttonPressScale: CGFloat = 0.96
    public static let cardPressScale: CGFloat = 0.99

    public static let fastDuration: Double = 0.12
    public static let fast = Animation.easeOut(duration: fastDuration)
    public static let base = Animation.spring(response: 0.28, dampingFraction: 0.86)
    public static let slow = Animation.spring(response: 0.36, dampingFraction: 0.88)

    public static func resolve(_ animation: Animation, reduceMotion: Bool, allowFade: Bool = true) -> Animation? {
        guard reduceMotion else { return animation }
        return allowFade ? .easeOut(duration: fastDuration) : nil
    }
}

/// 唯一浮层阴影修饰器：卡片禁用阴影，仅浮层/菜单/弹窗使用
public struct NotchFloatingSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat
    let useMaterial: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    if useMaterial && !reduceTransparency {
                        VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                    }
                    LinearGradient(colors: [NotchPalette.raised, NotchPalette.surface3],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .opacity(reduceTransparency || !useMaterial ? 1.0 : 0.97)
                }
                .clipShape(shape)
            }
            .overlay {
                shape.strokeBorder(NotchPalette.borderColor(for: contrast, strong: true), lineWidth: 0.75)
            }
            .shadow(color: Color.black.opacity(0.45), radius: 24, x: 0, y: 8)
    }
}

/// 键盘焦点环修饰器（Signal Blue，2pt，外扩 2pt）
public struct NotchFocusRingModifier: ViewModifier {
    let isFocused: Bool
    let cornerRadius: CGFloat

    public func body(content: Content) -> some View {
        content
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: cornerRadius + 2, style: .continuous)
                        .strokeBorder(NotchPalette.focusRing, lineWidth: 2)
                        .padding(-2)
                        .allowsHitTesting(false)
                }
            }
    }
}

/// 墨岩自定义开关样式：在非激活悬浮面板与失焦态下仍稳定呈现 Signal Blue 开启轨道，彻底避免系统 NSSwitch 变灰。
public struct NotchSwitchToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isHovered = false

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        let isOn = configuration.isOn
        let trackColor: Color = {
            if isOn {
                return isHovered && isEnabled ? NotchPalette.accent.opacity(0.92) : NotchPalette.accent
            }
            return isHovered && isEnabled ? Color.white.opacity(0.20) : Color.white.opacity(0.14)
        }()

        Button {
            guard isEnabled else { return }
            configuration.isOn.toggle()
        } label: {
            ZStack {
                Capsule(style: .circular)
                    .fill(trackColor)
                    .overlay {
                        Capsule(style: .circular)
                            .strokeBorder(
                                isOn
                                    ? Color.white.opacity(contrast == .increased ? 0.30 : 0.14)
                                    : NotchPalette.borderColor(for: contrast, strong: isHovered),
                                lineWidth: 0.75
                            )
                    }

                Circle()
                    .fill(Color.white)
                    .frame(width: 14, height: 14)
                    .shadow(color: Color.black.opacity(0.28), radius: 2, x: 0, y: 1)
                    .offset(x: isOn ? 7 : -7)
                    .animation(reduceMotion ? nil : NotchMotion.fast, value: isOn)
            }
            .frame(width: 32, height: 18)
            .frame(height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(NotchPressStyle(scale: 1))
        .disabled(!isEnabled)
        .notchFocusRing(radius: 10)
        .accessibilityValue(isOn ? "已打开" : "已关闭")
        .opacity(isEnabled ? 1.0 : 0.62)
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isHovered)
        .onHover { isHovered = $0 }
    }
}

extension View {
    public func notchFloatingSurface(
        cornerRadius: CGFloat = NotchRadius.l,
        useMaterial: Bool = true
    ) -> some View {
        modifier(NotchFloatingSurfaceModifier(cornerRadius: cornerRadius, useMaterial: useMaterial))
    }

    public func notchFocusRing(_ isFocused: Bool, cornerRadius: CGFloat = NotchRadius.s) -> some View {
        modifier(NotchFocusRingModifier(isFocused: isFocused, cornerRadius: cornerRadius))
    }
}
