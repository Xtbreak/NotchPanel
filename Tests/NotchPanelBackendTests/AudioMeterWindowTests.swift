import NotchPanelCore
@testable import NotchPanelBackend
import Testing

@Suite("AudioMeterWindowTests")
struct AudioMeterWindowTests {
    @Test("首帧立即上报，短促峰值不会在下一次刷新前被覆盖")
    func peaks() {
        let start = ContinuousClock.now
        var meter = AudioMeterWindow()
        #expect(meter.consume(mic: 0, system: 0, mixed: 0, now: start) == .level(mic: 0, system: 0, mixed: 0))
        #expect(meter.consume(mic: 0.8, system: 0.1, mixed: 0.9, now: start + .milliseconds(20)) == nil)
        #expect(meter.consume(mic: 0.2, system: 0.6, mixed: 0.5, now: start + .milliseconds(40))
                == .level(mic: 0.8, system: 0.6, mixed: 0.9))
        #expect(meter.consume(mic: 0, system: 0, mixed: 0, now: start + .milliseconds(80))
                == .level(mic: 0, system: 0, mixed: 0))
    }

    @Test("十秒持续电平最多更新 250 次，静音不重复刷新")
    func eventRate() {
        let start = ContinuousClock.now
        var meter = AudioMeterWindow()
        var updates = 0
        for i in 0..<500 {
            let value = Float(i + 1) / 500
            if meter.consume(mic: value, system: 0, mixed: value, now: start + .milliseconds(20 * i)) != nil {
                updates += 1
            }
        }
        #expect(updates == 250)
        #expect(meter.consume(mic: 0, system: 0, mixed: 0, flush: true, now: start + .milliseconds(9981))
                == .level(mic: 1, system: 0, mixed: 1))
        var silence = AudioMeterWindow()
        var silentUpdates = 0
        for i in 0..<500 {
            if silence.consume(mic: 0, system: 0, mixed: 0, now: start + .milliseconds(20 * i)) != nil {
                silentUpdates += 1
            }
        }
        #expect(silentUpdates == 1)
    }
}
