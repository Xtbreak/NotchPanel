import Foundation
import NotchPanelCore

/// 采集、文件封包、转写和数据库提交独立收尾。这里只跟踪尚未结束的工作。
@MainActor
final class RecordingJobs {
    enum Mutation {
        case save(RecordingItem)
        case delete
    }

    struct NamingJob {
        let token: UUID
        let task: Task<Void, Never>
    }

    var finishing: Set<UUID> = []
    var interruptedDuringStartup: UUID?
    var changingPause: UUID?
    var captureNaming: NamingAPIConfig?
    var captureWaiters: [CheckedContinuation<Void, Never>] = []
    var stopFailed = false
    var unsaved: [UUID: Mutation] = [:]
    var finalizers: [UUID: Task<Void, Never>] = [:]
    var naming: [UUID: NamingJob] = [:]
    var summary: (id: UUID, task: Task<RecordingSummaryResult, Error>)?

    func didTransition() {
        let waiters = captureWaiters
        captureWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    func waitForTransition() async {
        await withCheckedContinuation { captureWaiters.append($0) }
    }
}

extension AppStore {
    private static let indexError = "录音索引未保存"

    func reloadRecordings() async {
        // 从发起刷新到读取完成都可能发生改名、删除或转写回包，包括写入队列等待期间。
        let before = recordings
        let pending = pendingDeletion
        _ = await writes.enqueue { [self] in
            do {
                var fresh = try await services.recordingStore.loadAll()
                guard before == recordings, pending == pendingDeletion else { return true }
                if case .recording(let item, _) = pending {
                    fresh.removeAll { $0.id == item.id }
                }
                if !recordingJobs.unsaved.isEmpty {
                    let ids = recordingJobs.unsaved.keys
                    fresh.removeAll { ids.contains($0.id) }
                    fresh += recordings.filter { ids.contains($0.id) }
                    fresh.sort { $0.createdAt > $1.createdAt }
                }
                for index in fresh.indices {
                    let id = fresh[index].id
                    if case .failed = fresh[index].processingStatus { continue }
                    if recordingJobs.naming[id] != nil { fresh[index].processingStatus = .naming }
                    else if recordingJobs.finalizers[id] != nil { fresh[index].processingStatus = .transcribing }
                    else if fresh[index].processingStatus == .naming || fresh[index].processingStatus == .transcribing {
                        fresh[index].processingStatus = .ready
                    }
                }
                recordings = fresh
                if selectedRecordingID == nil { selectedRecordingID = fresh.first?.id }
                return true
            } catch {
                showNotice("录音列表读取失败，已保留现有内容")
                return false
            }
        }.value
    }

    @discardableResult
    func persistRecording(_ item: RecordingItem) -> Task<Bool, Never> {
        var durable = item
        // 云端工作只在当前进程运行。重开数据库时，不应残留已经不存在的工作状态。
        if durable.processingStatus == .failed(Self.indexError),
           case .save(let previous) = recordingJobs.unsaved[item.id] {
            durable.processingStatus = previous.processingStatus
        } else if durable.processingStatus == .naming || durable.processingStatus == .transcribing ||
                    durable.processingStatus == .failed(Self.indexError) {
            durable.processingStatus = .ready
        }
        return enqueueRecordingMutation(.save(durable), id: item.id)
    }

    @discardableResult
    func commitRecordingDeletion(id: UUID) -> Task<Bool, Never> {
        enqueueRecordingMutation(.delete, id: id)
    }

    /// 同一条录音严格按请求顺序写入。删除永远排在先前的写入之后。
    private func enqueueRecordingMutation(_ mutation: RecordingJobs.Mutation, id: UUID) -> Task<Bool, Never> {
        writes.enqueue { [self] in
            let store = services.recordingStore
            do {
                switch mutation {
                case .save(let item): try await store.upsert(item)
                case .delete: try await store.delete(id: id)
                }
                self.recordingJobs.unsaved[id] = nil
                if case .save(let item) = mutation,
                   let index = self.recordings.firstIndex(where: { $0.id == id }),
                   self.recordings[index].processingStatus == .failed(Self.indexError) {
                    self.recordings[index].processingStatus = item.processingStatus
                }
                return true
            } catch {
                self.recordingJobs.unsaved[id] = mutation
                switch mutation {
                case .save:
                    if let index = self.recordings.firstIndex(where: { $0.id == id }) {
                        self.recordings[index].processingStatus = .failed(Self.indexError)
                    }
                    self.showNotice("录音索引写入失败，音频已保留，退出前将重试")
                case .delete:
                    self.showNotice("录音删除失败，退出前将重试")
                }
                return false
            }
        }
    }

    /// 只等待本地封包和写入。停止时保留转写服务已交付的文字，不等待网络。
    func finishRecordingsForExit() async -> Bool {
        while isStartingRecording { await recordingJobs.waitForTransition() }
        if isRecording { await stopRecording() }
        while !recordingJobs.finishing.isEmpty { await recordingJobs.waitForTransition() }
        cancelRecordingAI()
        for id in Array(recordingJobs.finalizers.keys) {
            cancelRecordingFinalizer(id: id, persistTranscript: true)
        }
        await writes.drain()
        let retry = recordingJobs.unsaved
        for (id, mutation) in retry {
            _ = enqueueRecordingMutation(mutation, id: id)
        }
        await writes.drain()
        if recordingJobs.stopFailed {
            recordingJobs.stopFailed = false
            showNotice("录音未完整保存，请先检查音频文件")
            return false
        }
        return recordingJobs.unsaved.isEmpty
    }

    func cancelRecordingFinalizer(id: UUID, persistTranscript: Bool = false) {
        recordingJobs.finalizers.removeValue(forKey: id)?.cancel()
        activeASRTasks.removeValue(forKey: id)?.cancel()
        mergeDeliveredTranscript(id: id, persist: persistTranscript)
    }

    /// 用户在收到最后一句定稿前退出时，临时尾句仍保存为正文，不为它虚构时间。
    func deliveredSegments(id: UUID, text: String) -> [TranscriptSegment]? {
        guard var segments = activeTranscriptSegments[id], !segments.isEmpty else { return nil }
        let final = segments.map(\.text).joined()
        guard text.hasPrefix(final) else { return nil }
        if final != text {
            segments.append(.init(text: String(text.dropFirst(final.count)), start: nil))
        }
        return segments
    }

    /// 转写服务可能已经交付最终文本，但连接尚未关闭。正常收尾、退出和删除都先合并，
    /// 删除只更新将用于撤销的内存副本，是否写入由撤销或确认删除决定。
    @discardableResult
    func mergeDeliveredTranscript(id: UUID, persist: Bool) -> Int? {
        defer { activeTranscriptSegments[id] = nil }
        let text = activeTranscripts.removeValue(forKey: id)
        guard let index = recordings.firstIndex(where: { $0.id == id }) else { return nil }
        if recordings[index].processingStatus == .transcribing {
            recordings[index].processingStatus = .ready
        }
        guard let text, !text.isEmpty else { return index }
        let segments = deliveredSegments(id: id, text: text)
        if text != recordings[index].transcript || segments != recordings[index].transcriptSegments {
            recordings[index].transcript = text
            recordings[index].transcriptSegments = segments
            if persist { persistRecording(recordings[index]) }
        }
        return index
    }
}
