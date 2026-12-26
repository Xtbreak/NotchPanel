import Observation

/// 每次变化后在主线程重新订阅。窗口关闭时销毁该对象，未触发的 observation 只能弱引用它。
@MainActor
final class NotchPanelObservation<Value> {
    private let read: () -> Value
    private let update: (Value) -> Void

    init(read: @escaping () -> Value, update: @escaping (Value) -> Void) {
        self.read = read
        self.update = update
        observe()
    }

    private func observe() {
        let current = withObservationTracking {
            read()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observe() }
        }
        update(current)
    }
}
