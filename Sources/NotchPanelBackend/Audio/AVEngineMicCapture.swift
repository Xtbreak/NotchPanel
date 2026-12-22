import AVFoundation
import CoreAudio
import NotchPanelCore

enum RecordingError: String, LocalizedError {
    case capture = "无法采集音频，请检查设备和录音权限"
    case device = "所选麦克风不可用"
    case state = "当前录音状态不支持此操作"
    case aacUnavailable = "当前环境无法添加 AAC 音频编码输入"
    case encoding = "无法写入录音，请检查存储空间"
    case empty = "未采集到音频"
    case unsupported = "系统声音录制需要 macOS 14.2 或更高版本"

    var errorDescription: String? { rawValue }
}

enum Hardware {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
        -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func uint(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var key = address(selector)
        var value: UInt32 = 0
        var size: UInt32 = 4
        guard AudioObjectGetPropertyData(object, &key, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var key = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(object, &key, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}

final class AVEngineMicCapture {
    private let engine = AVAudioEngine()
    let ring = LockFreeAudioRingBuffer()
    private var installed = false

    private static func devices() -> [(AudioDeviceID, AudioInputDevice)] {
        var key = Hardware.address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(Hardware.system, &key, 0, nil, &size) == noErr,
              size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / 4)
        guard AudioObjectGetPropertyData(Hardware.system, &key, 0, nil, &size, &ids) == noErr else { return [] }
        let defaultID = Hardware.uint(Hardware.system, kAudioHardwarePropertyDefaultInputDevice)
        return ids.compactMap { id in
            var streams = Hardware.address(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeInput)
            var length: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &length) == noErr, length > 0,
                  let uid = Hardware.string(id, kAudioDevicePropertyDeviceUID),
                  let name = Hardware.string(id, kAudioObjectPropertyName) else { return nil }
            let transport = Hardware.uint(id, kAudioDevicePropertyTransportType)
            return (id, AudioInputDevice(uid: uid, name: name,
                                         isBuiltIn: transport == kAudioDeviceTransportTypeBuiltIn,
                                         isDefault: id == defaultID))
        }
    }

    static func availableInputDevices() -> [AudioInputDevice] {
        devices().map { $0.1 }
    }

    func start(uid: String?) throws -> Double {
        let node = engine.inputNode
        if let uid {
            guard var id = Self.devices().first(where: { $0.1.uid == uid })?.0,
                  let unit = node.audioUnit,
                  AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                       kAudioUnitScope_Global, 0, &id, 4) == noErr else {
                throw RecordingError.device
            }
        }
        let format = node.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0,
              format.commonFormat == .pcmFormatFloat32 else { throw RecordingError.device }
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { [ring] buffer, _ in
            ring.push(buffer.audioBufferList)
        }
        installed = true
        do { try engine.start() } catch {
            stop()
            throw RecordingError.capture
        }
        return format.sampleRate
    }

    func stop() {
        guard installed else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        installed = false
    }

    deinit { stop() }
}
