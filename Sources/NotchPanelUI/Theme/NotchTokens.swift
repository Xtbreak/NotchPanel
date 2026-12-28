import AppKit
import NotchPanelCore
import QuartzCore
import SwiftUI

/// 近黑工作台、深灰选中底、柔和灰白正文。状态同时使用图形或文字标识。
public enum NotchPalette {
    static func rgb(_ value: UInt32) -> Color {
        Color(.sRGB, red: Double(value >> 16 & 255) / 255,
              green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }

    public static let canvas = rgb(0x0C0C0C)
    public static let inset = rgb(0x101010)
    public static let surface1 = rgb(0x191919)
    public static let surface2 = rgb(0x242424)
    public static let surface3 = rgb(0x292929)

    static let highlight = rgb(0xFFFFFF)
    public static let hoverOverlay = highlight.opacity(0.09)
    public static let pressedOverlay = highlight.opacity(0.15)
    public static let selectedTint = accent.opacity(0.14)
    public static let selectedTintHover = accent.opacity(0.17)
    public static let selectedTintPressed = accent.opacity(0.21)

    public static let borderHairline = highlight.opacity(0.085)
    public static let borderStrong = highlight.opacity(0.25)
    public static let borderContrast = highlight.opacity(0.46)
    public static let separator = highlight.opacity(0.11)
    public static let focusRing = rgb(0x747474)

    public static let textPrimary = rgb(0xC1C1C1)
    public static let textSecondary = rgb(0xA4A4A4)
    public static let textTertiary = rgb(0x939393)
    public static let textDisabled = rgb(0x909090)

    public static let accent = rgb(0xAEAEAE)
    public static let actionText = rgb(0xE1E1E1)
    public static let destructiveText = actionText
    public static let recording = rgb(0xCECECE)
    public static let recordingAmber = textPrimary
    public static let success = rgb(0xB3B3B3)
    public static let warning = rgb(0xCACACA)
    public static let danger = rgb(0xDCDCDC)
    public static let claudeLavender = rgb(0xB3B3B3)
    public static let completionPulse = rgb(0xD8D8D8)

    // 保留额度等级语义，以环长和数值辅助区分。
    public static let quotaFull = rgb(0xD2D2D2)
    public static let quotaSufficient = textPrimary
    public static let quotaModerate = success
    public static let quotaLow = rgb(0xA2A2A2)

    static func focusColor(for contrast: ColorSchemeContrast) -> Color {
        contrast == .increased ? actionText : focusRing
    }

    public static func borderColor(for contrast: ColorSchemeContrast, strong: Bool = false) -> Color {
        if contrast == .increased {
            return strong ? highlight.opacity(0.60) : borderContrast
        }
        return strong ? borderStrong : borderHairline
    }

    public static func separatorColor(for contrast: ColorSchemeContrast) -> Color {
        contrast == .increased ? highlight.opacity(0.32) : separator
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

    public static var islandMorphCurve: CAMediaTimingFunction { .init(controlPoints: 0.24, 0.52, 0.25, 1) }
    public static var expoOutCurve: CAMediaTimingFunction { .init(controlPoints: 0.16, 1, 0.3, 1) }
    public static var softCollapseCurve: CAMediaTimingFunction { .init(controlPoints: 0.36, 0, 0.27, 1) }

    public static let shellExpandDuration: Double = 0.27
    public static let shellCollapseDuration: Double = 0.21
    public static let contentInDelay: Double = 0.03
    public static let contentInDuration: Double = 0.16
    public static let contentOutDuration: Double = 0.132
    public static let popoverExpandDuration: Double = 0.20
    public static let popoverCollapseDuration: Double = 0.16
    public static let popoverContentInDelay: Double = 0.022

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

/// 仅焦点出现时读取尺寸。接近半高的圆角用正圆端部，避免连续圆角在短边留下方形突起。
public struct NotchFocusRingModifier: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    let isFocused: Bool
    let cornerRadius: CGFloat
    var outset: CGFloat = 2

    public func body(content: Content) -> some View {
        content.overlay {
            if isFocused {
                GeometryReader { geometry in
                    let radius = cornerRadius + outset
                    if radius >= min(geometry.size.width, geometry.size.height) / 2 - 1 {
                        Capsule(style: .circular)
                            .strokeBorder(NotchPalette.focusColor(for: contrast), lineWidth: 2)
                    } else {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(NotchPalette.focusColor(for: contrast), lineWidth: 2)
                    }
                }
                .padding(-outset)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

public struct NotchSwitchToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isHovered = false

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        let isOn = configuration.isOn
        let hovered = isHovered && isEnabled
        let fill = isOn ? NotchPalette.switchOn : NotchPalette.switchOff
        let slide = Animation.timingCurve(0.26, 0.69, 0.29, 1, duration: 0.165)
        Button {
            configuration.isOn.toggle()
        } label: {
            ZStack {
                Capsule(style: .circular)
                    .fill(fill)
                    .overlay {
                        Capsule(style: .circular).fill(hovered ? NotchPalette.hoverOverlay : Color.clear)
                        Capsule(style: .circular).strokeBorder(
                            NotchPalette.highlight.opacity(contrast == .increased ? 0.88 : hovered ? 0.55 : 0.33),
                            lineWidth: contrast == .increased ? 1 : 0.75
                        )
                    }
                    .animation(reduceMotion ? nil : NotchMotion.fast, value: hovered)

                Circle()
                    .fill(isOn ? NotchPalette.ink : NotchPalette.porcelain)
                    .frame(width: 14, height: 14)
                    .shadow(color: Color.black.opacity(0.24), radius: 1.5, y: 1)
                    .offset(x: isOn ? 7 : -7)
            }
            .frame(width: 32, height: 18)
            .animation(reduceMotion ? nil : slide, value: isOn)
            .frame(height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(NotchPressStyle(scale: 1))
        .notchFocusRing(radius: 12)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
        .opacity(isEnabled ? 1 : 0.55)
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
