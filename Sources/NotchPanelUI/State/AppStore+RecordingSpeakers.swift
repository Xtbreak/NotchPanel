import Foundation
import NotchPanelCore

private func defaultSpeakerName(_ id: String) -> String { "说话人 \(id)" }

extension AppStore {
    func speakerName(recordingID: UUID, speakerID: String) -> String {
        if activeRecordingSessionID == recordingID {
            return liveSpeakerNames[speakerID] ?? defaultSpeakerName(speakerID)
        }
        return recordings.first { $0.id == recordingID }?.speakerNames?[speakerID] ?? defaultSpeakerName(speakerID)
    }

    /// 名字只按当前录音的本地编号关联，随后到达的分句也自动使用新名字。
    @discardableResult
    func renameSpeaker(recordingID: UUID, speakerID: String, name: String) -> Bool {
        guard acceptsEdits, !speakerID.isEmpty else { return false }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 24, !trimmed.contains(where: \.isNewline),
              !trimmed.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
            showNotice("说话人名称请使用不超过 24 个字的单行文字")
            return false
        }
        let alias = trimmed.isEmpty || trimmed == defaultSpeakerName(speakerID) ? nil : trimmed
        if activeRecordingSessionID == recordingID {
            guard activeTranscriptSegments[recordingID]?.contains(where: { $0.speakerID == speakerID }) == true else { return false }
            liveSpeakerNames[speakerID] = alias
            return true
        }
        guard let index = recordings.firstIndex(where: { $0.id == recordingID }),
              recordings[index].transcriptSegments?.contains(where: { $0.speakerID == speakerID }) == true else { return false }
        var names = recordings[index].speakerNames ?? [:]
        guard names[speakerID] != alias else { return true }
        names[speakerID] = alias
        recordings[index].speakerNames = names.isEmpty ? nil : names
        persistRecording(recordings[index])
        return true
    }
}

extension RecordingItem {
    /// 仅在用户生成笔记时构造带说话人的副本。原文、搜索和点击定位不拼接名字。
    var transcriptForSummary: String? {
        guard let segments = transcriptSegments,
              segments.contains(where: { $0.speakerID?.isEmpty == false }),
              segments.map(\.text).joined() == transcript else { return nil }
        var output = ""
        var previous: String?
        for segment in segments where !segment.text.isEmpty {
            let id = segment.speakerID.flatMap { $0.isEmpty ? nil : $0 }
            if output.isEmpty || previous != id {
                if !output.isEmpty { output += "\n" }
                let label = id.map { speakerNames?[$0] ?? defaultSpeakerName($0) } ?? "说话人未确定"
                // 只转义发送给总结模型的标签分隔符，保留用户在本地填写的原名。
                let safeLabel = label.replacingOccurrences(of: "【", with: "（").replacingOccurrences(of: "】", with: "）")
                output += "【\(safeLabel)】"
                previous = id
            }
            output += segment.text
        }
        return output
    }
}
