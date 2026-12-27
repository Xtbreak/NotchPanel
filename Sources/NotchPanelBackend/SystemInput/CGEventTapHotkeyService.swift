import AppKit
import ApplicationServices
import NotchPanelCore

// The tap source runs exclusively on the main run loop, alongside configuration and disposal.
@MainActor
public final class CGEventTapHotkeyService: HotkeyServiceProtocol, @unchecked Sendable {
    // A callback already queued before isolated deinit must not retain a dying service.
    private final class TapContext: Sendable {
        @MainActor weak var owner: CGEventTapHotkeyService?
    }
    private let context = TapContext()
    private let statuses = AsyncStream<HotkeyListenerStatus>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private let triggers = AsyncStream<HotkeyAction>.makeStream(bufferingPolicy: .bufferingNewest(16))
    public nonisolated var statusStream: AsyncStream<HotkeyListenerStatus> { statuses.stream }
    public nonisolated var triggerStream: AsyncStream<HotkeyAction> { triggers.stream }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var retry: Task<Void, Never>?
    private var capture: AsyncStream<HotkeyCaptureEvent>.Continuation?
    private var bindings: [(HotkeyBinding, HotkeyAction)] = []
    private var single = FnGestureRecognizer(mode: .single)
    private var double = FnGestureRecognizer(mode: .double)
    private var pendingSingle: Task<Void, Never>?
    private var keyCount = 0

    public nonisolated init() {}

    isolated deinit {
        disconnect()
        capture?.finish()
        statuses.continuation.finish()
        triggers.continuation.finish()
    }

    public func apply(summon: HotkeyBinding?, recording: HotkeyBinding?) async {
        bindings = Self.resolvedBindings(summon: summon, recording: recording)
        resetGestures()
        connect()
    }

    public func beginCapture(target: HotkeyAction) async -> AsyncStream<HotkeyCaptureEvent> {
        let pair = AsyncStream<HotkeyCaptureEvent>.makeStream()
        capture?.yield(.cancelled)
        capture?.finish()
        capture = pair.continuation
        resetGestures()
        connect()
        return pair.stream
    }

    public func endCapture() async { finishCapture(.cancelled) }

    private func finishCapture(_ result: HotkeyCaptureEvent) {
        guard let capture else { return }
        self.capture = nil
        capture.yield(result)
        capture.finish()
        resetGestures()
        connect()
    }

    public func requestAccessibilityPermission() async -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        connect()
        return trusted
    }

    private func disconnect() {
        retry?.cancel()
        retry = nil
        if let source { CFRunLoopSourceInvalidate(source) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
        resetGestures()
    }

    private func connect() {
        guard !bindings.isEmpty || capture != nil else {
            disconnect()
            statuses.continuation.yield(.disabled)
            return
        }
        guard AXIsProcessTrusted() || CGPreflightListenEventAccess() else {
            disconnect()
            statuses.continuation.yield(.missingPermission)
            retry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.connect()
            }
            return
        }
        retry?.cancel()
        retry = nil
        if tap == nil {
            context.owner = self
            let mask = (CGEventMask(1) << CGEventType.flagsChanged.rawValue)
                | (CGEventMask(1) << CGEventType.keyDown.rawValue)
                | (CGEventMask(1) << NSEvent.EventType.systemDefined.rawValue)
            guard let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                eventsOfInterest: mask, callback: { _, type, event, context in
                    if let context {
                        let box = Unmanaged<TapContext>.fromOpaque(context).takeUnretainedValue()
                        MainActor.assumeIsolated { box.owner?.receive(type, event) }
                    }
                    return Unmanaged.passUnretained(event)
                }, userInfo: Unmanaged.passUnretained(context).toOpaque()
            ), let runSource = CFMachPortCreateRunLoopSource(nil, port, 0) else {
                statuses.continuation.yield(.error("无法创建快捷键监听"))
                return
            }
            tap = port
            source = runSource
            CFRunLoopAddSource(CFRunLoopGetMain(), runSource, .commonModes)
        }
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        statuses.continuation.yield(.listening)
    }

    private func resetGestures() {
        pendingSingle?.cancel()
        pendingSingle = nil
        single.reset()
        double.reset()
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            resetGestures()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        if type.rawValue == NSEvent.EventType.systemDefined.rawValue {
            if NSEvent(cgEvent: event)?.subtype.rawValue == 8 {
                cancelPartial()
            }
            return
        }
        let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags.rawValue
        if type == .flagsChanged {
            handleFlags(code, flags, Double(event.timestamp) / 1e9)
        } else if type == .keyDown {
            keyCount &+= 1
            cancelPartial()
            guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return }
            let modifiers = flags & FnGestureRecognizer.modifierMask
            if capture != nil {
                if code == 53 { finishCapture(.cancelled); return }
                guard modifiers != 0 else { return }
                let symbols: [(UInt64, String)] = [(0x100000,"⌘"), (0x80000,"⌥"), (0x40000,"⌃"), (0x20000,"⇧")]
                let prefix = symbols.filter { modifiers & $0.0 != 0 }.map(\.1).joined()
                let key = NSEvent(cgEvent: event)?.charactersIgnoringModifiers?.uppercased() ?? "键\(code)"
                finishCapture(.captured(.combo(keyCode: code, modifiers: modifiers, displayLabel: prefix + key)))
            } else {
                for (binding, action) in bindings where Self.matches(binding, code: code, flags: flags) {
                    triggers.continuation.yield(action)
                }
            }
        }
    }

    // 显示文字与 Caps Lock 等附加标志不影响按键匹配。旧配置若冲突，保留唤出操作。
    nonisolated static func resolvedBindings(summon: HotkeyBinding?, recording: HotkeyBinding?)
        -> [(HotkeyBinding, HotkeyAction)] {
        var result: [(HotkeyBinding, HotkeyAction)] = []
        if let summon { result.append((summon, .summonPanel)) }
        guard let recording, summon?.conflicts(with: recording) != true else { return result }
        result.append((recording, .toggleRecording))
        return result
    }

    nonisolated static func matches(_ binding: HotkeyBinding, code: UInt16, flags: UInt64) -> Bool {
        guard case let .combo(key, modifiers, _) = binding else { return false }
        return key == code && (flags ^ modifiers) & FnGestureRecognizer.modifierMask == 0
    }

    private func cancelPartial() {
        pendingSingle?.cancel()
        single.cancelGesture()
        double.cancelGesture()
    }

    private func handleFlags(_ code: UInt16, _ flags: UInt64, _ time: Double) {
        if flags & FnGestureRecognizer.modifierMask != 0 { cancelPartial(); return }
        let wantsSingle = capture != nil || bindings.contains { $0.0 == .fnSingle }
        let wantsDouble = capture != nil || bindings.contains { $0.0 == .fnDouble }
        if !wantsDouble {
            if wantsSingle && single.flagsChanged(keyCode: code, flags: flags, time: time, keyCount: keyCount) {
                emit(.fnSingle)
            }
            return
        }
        let previous = double.firstRelease
        if double.flagsChanged(keyCode: code, flags: flags, time: time, keyCount: keyCount) {
            pendingSingle?.cancel()
            emit(.fnDouble)
        } else if wantsSingle && previous != double.firstRelease {
            pendingSingle?.cancel()
            guard double.firstRelease != nil else { return }
            // Only defer a single click when a double click is also possible.
            pendingSingle = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.emit(.fnSingle)
            }
        }
    }

    private func emit(_ binding: HotkeyBinding) {
        if capture != nil { finishCapture(.captured(binding)); return }
        for (candidate, action) in bindings where candidate == binding {
            triggers.continuation.yield(action)
        }
    }
}
