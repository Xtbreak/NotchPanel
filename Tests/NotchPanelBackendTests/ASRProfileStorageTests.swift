import Foundation
import Testing
import NotchPanelCore
@testable import NotchPanelBackend

@Suite("ASRProfileStorageTests")
struct ASRProfileStorageTests {
    @Test("旧配置、两家内置服务和多套自定义配置分别保留模型、区域及凭据")
    func roundTrip() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let io = KeychainSpy()
        func open() -> KeychainAndSettingsStore {
            KeychainAndSettingsStore(baseDir: root, secretBackend: SystemKeychain(io: io))
        }
        var config = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"asr":{"enabled":true,"model":"original","workspaceID":"custom","region":"international"}}"#.utf8))
        #expect(config.asr.provider == .qwen)
        #expect(!config.asr.doubaoSpeakerDiarization)
        let qwen = config.asr
        let q = UUID().uuidString, d = UUID().uuidString, n = UUID().uuidString
        try await open().commitAPISettings(config, asrKey: q, namingKey: n)
        config.asr.provider = .doubao
        config.asr.doubaoSmoothing = false
        config.asr.doubaoSpeakerDiarization = true
        #expect(try await open().credential(for: .asr(config.asr), probe: true) == nil)
        try await open().commitAPISettings(config, asrKey: d, namingKey: nil)
        var doubao = config.asr
        let restored = await open().load()
        #expect(restored.asr == doubao)
        #expect(restored.asr.doubaoSpeakerDiarization)
        let other = try await open().credential(for: .asr(qwen), probe: true) == q
        #expect(other)
        await #expect(throws: CloudFailure.self) { try await open().credential(for: .asr(qwen), probe: false) }
        let first = ASRProfile(name: "公司", endpoint: "wss://a.example.com/service", model: "m")
        let second = ASRProfile(name: "测试", endpoint: "wss://b.example.com/service", model: "m", dialect: .doubao)
        let a = UUID().uuidString, b = UUID().uuidString
        for (profile, value) in [(first, a), (second, b)] {
            config.asr.profiles.append(profile)
            config.asr.profileID = profile.id
            try await open().commitAPISettings(config, asrKey: value, namingKey: nil)
        }
        doubao.profiles = [first, second]
        for (id, value) in [(first.id, a), (second.id, b)] {
            config.asr.profileID = id
            try await open().commitAPISettings(config, asrKey: nil, namingKey: nil)
            let loaded = await open().load()
            #expect(loaded.asr == config.asr)
            let matches = try await open().credential(for: .asr(config.asr), probe: false) == value
            #expect(matches)
            #expect(await open().hasSecret(for: .customASR(id)))
        }
        config.asr = doubao
        try await open().commitAPISettings(config, asrKey: nil, namingKey: nil)
        let usingDoubao = try await open().credential(for: .asr(config.asr), probe: false) == d
        #expect(usingDoubao)
        config.asr.provider = .qwen
        try await open().commitAPISettings(config, asrKey: nil, namingKey: nil)
        let usingQwen = try await open().credential(for: .asr(config.asr), probe: false) == q
        let naming = try await open().credential(for: .naming(config.naming), probe: false) == n
        #expect(usingQwen && naming)
        #expect(config.asr.activeModel == "original" && config.asr.workspaceID == "custom")
        let disk = try Data(contentsOf: root.appendingPathComponent("settings.json"))
        let clean = [q, d, n, a, b].allSatisfy { disk.range(of: Data($0.utf8)) == nil }
        #expect(clean)
    }

    @Test("地址、协议或保存路径变化时绝不重放原有密钥，普通设置不得绕过验证")
    func binding() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = KeychainAndSettingsStore(baseDir: root, secretBackend: SystemKeychain(io: KeychainSpy()))
        var saved = AppSettings()
        let profile = ASRProfile(name: "A", endpoint: "wss://speech.example.org/a", model: "x")
        saved.asr.profiles = [profile]
        saved.asr.profileID = profile.id
        try await store.commitAPISettings(saved, asrKey: UUID().uuidString, namingKey: nil)
        for changeProtocol in [true, false] {
            var changed = saved
            if changeProtocol { changed.asr.profiles[0].dialect = .doubao }
            else { changed.asr.profiles[0].endpoint += "/new" }
            await #expect(throws: CloudFailure.self) { try await store.credential(for: .asr(changed.asr), probe: true) }
            await #expect(throws: APIConfigurationFailure.self) {
                try await store.commitAPISettings(changed, asrKey: nil, namingKey: nil)
            }
            await #expect(throws: APIConfigurationFailure.self) { try await store.save(changed) }
            #expect(await store.load().asr == saved.asr)
        }
    }
}
