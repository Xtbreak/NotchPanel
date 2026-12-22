import CoreAudio
import Foundation

protocol SystemCapture: AnyObject {
    var ring: LockFreeAudioRingBuffer { get }
    func start() throws -> Double
    func stop()
}

@available(macOS 14.2, *)
final class CoreAudioSystemTapCapture: SystemCapture {
    let ring = LockFreeAudioRingBuffer()
    private var tap: AudioObjectID = 0
    private var device: AudioDeviceID = 0
    private var proc: AudioDeviceIOProcID?

    private func check(_ status: OSStatus) throws {
        guard status == noErr else { throw RecordingError.capture }
    }

    func start() throws -> Double {
        do {
            var pid = getpid()
            var process: AudioObjectID = 0
            var key = Hardware.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
            var size = UInt32(MemoryLayout.size(ofValue: process))
            try check(AudioObjectGetPropertyData(Hardware.system, &key, UInt32(MemoryLayout<pid_t>.size),
                                                 &pid, &size, &process))
            guard process != kAudioObjectUnknown else { throw RecordingError.capture }
            let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [process])
            description.isPrivate = true
            description.muteBehavior = .unmuted
            try check(AudioHardwareCreateProcessTap(description, &tap))

            var format = AudioStreamBasicDescription()
            key = Hardware.address(kAudioTapPropertyFormat)
            size = UInt32(MemoryLayout.size(ofValue: format))
            try check(AudioObjectGetPropertyData(tap, &key, 0, nil, &size, &format))
            guard format.mFormatID == kAudioFormatLinearPCM,
                  format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                  format.mBitsPerChannel == 32, format.mSampleRate > 0 else {
                throw RecordingError.capture
            }
            let subTap: [String: Any] = [
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true
            ]
            let configuration: [String: Any] = [
                kAudioAggregateDeviceNameKey: "NotchPanel Capture",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceTapListKey: [subTap]
            ]
            try check(AudioHardwareCreateAggregateDevice(configuration as CFDictionary, &device))
            let context = Unmanaged.passUnretained(ring).toOpaque()
            try check(AudioDeviceCreateIOProcID(device, { _, _, input, _, _, _, context in
                if let context {
                    Unmanaged<LockFreeAudioRingBuffer>.fromOpaque(context).takeUnretainedValue().push(input)
                }
                return noErr
            }, context, &proc))
            guard let proc else { throw RecordingError.capture }
            try check(AudioDeviceStart(device, proc))
            return format.mSampleRate
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        if let proc {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
            self.proc = nil
        }
        if device != 0 {
            AudioHardwareDestroyAggregateDevice(device)
            device = 0
        }
        if tap != 0 {
            AudioHardwareDestroyProcessTap(tap)
            tap = 0
        }
    }

    deinit { stop() }
}
