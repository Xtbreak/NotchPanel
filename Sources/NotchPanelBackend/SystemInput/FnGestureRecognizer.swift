import NotchPanelCore

public struct FnGestureRecognizer: Sendable {
    public enum Mode: Sendable { case single, double }
    static let modifierMask = HotkeyBinding.modifierMask
    private let mode: Mode
    private var start: (time: Double, keyCount: Int)?
    private var lastTrigger: Double?
    private(set) var firstRelease: Double?

    public init(mode: Mode) { self.mode = mode }

    public mutating func reset() {
        cancelGesture()
        lastTrigger = nil
    }

    mutating func cancelGesture() {
        start = nil
        firstRelease = nil
    }

    public mutating func systemDefined(subtype: Int) {
        if subtype == 8 { cancelGesture() }
    }

    public mutating func flagsChanged(
        keyCode: UInt16, flags: UInt64, time: Double, keyCount: Int
    ) -> Bool {
        if flags & Self.modifierMask != 0 || (start != nil && start?.keyCount != keyCount) {
            cancelGesture()
            return false
        }
        guard keyCode == 63 else { return false }
        if flags & 0x800000 != 0 {
            if let lastTrigger, time < lastTrigger + (mode == .double ? 0.30 : 0.50) {
                return false
            }
            if start == nil { start = (time, keyCount) }
            return false
        }
        guard let press = start else { return false }
        start = nil
        guard time >= press.time, time <= press.time + 0.35 else {
            cancelGesture()
            return false
        }
        if mode == .double {
            guard let firstRelease, time >= firstRelease, time <= firstRelease + 0.45 else {
                firstRelease = time
                return false
            }
            self.firstRelease = nil
        }
        if let lastTrigger, time < lastTrigger + 0.50 { return false }
        lastTrigger = time
        return true
    }
}
