import CoreAudio
import Darwin

// 每个游标仅由一端推进。macOS 14 上用带内存屏障的 64 位原子操作发布帧。
final class LockFreeAudioRingBuffer: @unchecked Sendable {
    private let capacity: Int
    private let samples: UnsafeMutablePointer<Float>
    private let readIndex = UnsafeMutablePointer<Int64>.allocate(capacity: 1)
    private let writeIndex = UnsafeMutablePointer<Int64>.allocate(capacity: 1)

    init(capacity: Int = 131_072) {
        precondition(capacity > 0)
        self.capacity = capacity
        samples = .allocate(capacity: capacity * 2)
        samples.initialize(repeating: 0, count: capacity * 2)
        readIndex.initialize(to: 0)
        writeIndex.initialize(to: 0)
    }

    deinit {
        samples.deallocate()
        readIndex.deallocate()
        writeIndex.deallocate()
    }

    // 实时线程直接复制交错或平面 PCM，单声道复制到左右两侧，满时丢弃新帧。
    @discardableResult
    func write(left: UnsafePointer<Float>, right: UnsafePointer<Float>,
               stride: Int, frames: Int) -> Int {
        let start = Int(OSAtomicAdd64Barrier(0, writeIndex))
        let free = capacity - (start - Int(OSAtomicAdd64Barrier(0, readIndex)))
        let count = min(free, frames)
        guard count > 0 else { return 0 }
        var position = start % capacity
        for i in 0..<count {
            samples[position * 2] = left[i * stride]
            samples[position * 2 + 1] = right[i * stride]
            position += 1
            if position == capacity { position = 0 }
        }
        OSAtomicAdd64Barrier(Int64(count), writeIndex)
        return count
    }

    func push(_ list: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard !buffers.isEmpty, let data = buffers[0].mData else { return }
        let stride = Int(buffers[0].mNumberChannels)
        guard stride > 0 else { return }
        let left = data.assumingMemoryBound(to: Float.self)
        var right = stride > 1 ? left + 1 : left
        let frames = Int(buffers[0].mDataByteSize) / (4 * stride)
        if stride == 1, buffers.count > 1 {
            guard let other = buffers[1].mData, buffers[1].mNumberChannels == 1,
                  Int(buffers[1].mDataByteSize) >= frames * 4 else { return }
            right = other.assumingMemoryBound(to: Float.self)
        }
        write(left: left, right: right, stride: stride, frames: frames)
    }

    func read() -> [Float] {
        let start = Int(OSAtomicAdd64Barrier(0, readIndex))
        let count = Int(OSAtomicAdd64Barrier(0, writeIndex)) - start
        guard count > 0 else { return [] }
        let offset = start % capacity
        let first = min(count, capacity - offset)
        var result = Array(UnsafeBufferPointer(start: samples + offset * 2, count: first * 2))
        if first < count {
            result.append(contentsOf: UnsafeBufferPointer(start: samples, count: (count - first) * 2))
        }
        OSAtomicAdd64Barrier(Int64(count), readIndex)
        return result
    }

    func discard() {
        let start = OSAtomicAdd64Barrier(0, readIndex)
        OSAtomicAdd64Barrier(OSAtomicAdd64Barrier(0, writeIndex) - start, readIndex)
    }
}
